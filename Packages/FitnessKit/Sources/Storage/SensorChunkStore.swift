import Foundation
import GRDB
import DomainModels
import SensorCapture

public enum SensorChunkError: Error, Equatable, Sendable {
    case unsupportedSchema(Int)
    case checksumMismatch(UUID)
    case unreadable(UUID)
}

struct SensorChunkRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "sensor_chunk"
    var chunkId: String
    var sessionId: String
    var chunkIndex: Int
    var startTimestamp: Double
    var endTimestamp: Double
    var sampleCount: Int
    var actualRateHz: Double
    var gapCount: Int
    var byteCount: Int
    var sha256: String
    var relativePath: String
    var metadata: ChunkMetadata
    var receivedAt: Date
}

public typealias SensorCoverage = MotionCoverage

/// The iPhone's copy of Watch motion chunks: files under `directory`, indexed in SQLite.
public struct SensorChunkStore: Sendable {
    public let database: AppDatabase
    public let directory: URL

    public init(database: AppDatabase, directory: URL) {
        self.database = database
        self.directory = directory
    }

    /// Default location next to the database.
    public static func defaultDirectory() throws -> URL {
        try FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "SensorChunks", directoryHint: .isDirectory)
    }

    public enum IngestResult: Sendable, Equatable { case stored, duplicate }

    /// Verifies and stores a received chunk. Idempotent by chunk id.
    /// Throws (and so withholds the acknowledgement) when the bytes don't match the checksum.
    @discardableResult
    public func ingest(_ metadata: ChunkMetadata, file: URL, now: Date = .now) async throws -> IngestResult {
        guard metadata.schemaVersion == ChunkMetadata.currentSchemaVersion else {
            throw SensorChunkError.unsupportedSchema(metadata.schemaVersion)
        }
        guard let data = try? Data(contentsOf: file) else { throw SensorChunkError.unreadable(metadata.chunkId) }
        guard ChunkCodec.sha256Hex(data) == metadata.sha256 else { throw SensorChunkError.checksumMismatch(metadata.chunkId) }

        let relative = "\(metadata.sessionId.uuidString)/\(metadata.chunkId.uuidString).ftmc"
        let target = directory.appending(path: relative)
        let existing = try await database.reader.read { db in
            try SensorChunkRecord.fetchOne(db, key: metadata.chunkId.uuidString)
        }
        if let existing {
            // Never overwrite a committed chunk; only repair a missing file with identical bytes.
            if existing.sha256 == metadata.sha256, !FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: target, options: .atomic)
            }
            return .duplicate
        }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        // File first, row last: a row always points at a complete file.
        try data.write(to: target, options: .atomic)

        return try await database.writer.write { db in
            if try SensorChunkRecord.exists(db, key: metadata.chunkId.uuidString) { return .duplicate }
            try SensorChunkRecord(
                chunkId: metadata.chunkId.uuidString,
                sessionId: metadata.sessionId.uuidString,
                chunkIndex: metadata.chunkIndex,
                startTimestamp: metadata.startTimestamp,
                endTimestamp: metadata.endTimestamp,
                sampleCount: metadata.sampleCount,
                actualRateHz: metadata.actualRateHz,
                gapCount: metadata.gapCount,
                byteCount: metadata.byteCount,
                sha256: metadata.sha256,
                relativePath: relative,
                metadata: metadata,
                receivedAt: now
            ).insert(db)
            return .stored
        }
    }

    public func chunks(sessionId: UUID) async throws -> [ChunkMetadata] {
        try await database.reader.read { db in
            try SensorChunkRecord
                .filter(Column("sessionId") == sessionId.uuidString)
                .order(Column("chunkIndex"))
                .fetchAll(db)
                .map(\.metadata)
        }
    }

    /// Decoded samples of one chunk, verified against its checksum.
    public func samples(chunkId: UUID) async throws -> [MotionSample] {
        let record = try await database.reader.read { db in try SensorChunkRecord.fetchOne(db, key: chunkId.uuidString) }
        guard let record, let data = try? Data(contentsOf: directory.appending(path: record.relativePath)) else {
            throw SensorChunkError.unreadable(chunkId)
        }
        guard ChunkCodec.sha256Hex(data) == record.sha256 else { throw SensorChunkError.checksumMismatch(chunkId) }
        return try ChunkCodec.decode(data)
    }

    public func coverage(sessionId: UUID) async throws -> SensorCoverage {
        try await coverageBySession()[sessionId] ?? .empty
    }

    public func coverageBySession() async throws -> [UUID: SensorCoverage] {
        try await database.reader.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT sessionId, COUNT(*) AS n, SUM(sampleCount) AS samples, SUM(gapCount) AS gaps,
                       SUM(byteCount) AS bytes, SUM(endTimestamp - startTimestamp) AS seconds,
                       SUM(actualRateHz * sampleCount) AS weightedRate
                FROM sensor_chunk GROUP BY sessionId
                """)
            var result: [UUID: SensorCoverage] = [:]
            for row in rows {
                guard let id = UUID(uuidString: row["sessionId"]) else { continue }
                let samples: Int = row["samples"] ?? 0
                let weighted: Double = row["weightedRate"] ?? 0
                result[id] = SensorCoverage(
                    chunkCount: row["n"], sampleCount: samples, gapCount: row["gaps"] ?? 0,
                    bytes: row["bytes"] ?? 0, seconds: row["seconds"] ?? 0,
                    meanRateHz: samples > 0 ? weighted / Double(samples) : 0
                )
            }
            return result
        }
    }

    /// Total raw data held on the iPhone.
    public func usage() async throws -> (chunks: Int, bytes: Int) {
        try await database.reader.read { db in
            let row = try Row.fetchOne(db, sql: "SELECT COUNT(*) AS n, COALESCE(SUM(byteCount), 0) AS bytes FROM sensor_chunk")
            return (row?["n"] ?? 0, row?["bytes"] ?? 0)
        }
    }

    /// Deletes one workout's raw chunks (rows and files).
    public func deleteChunks(sessionId: UUID) async throws {
        _ = try await database.writer.write { db in
            try SensorChunkRecord.filter(Column("sessionId") == sessionId.uuidString).deleteAll(db)
        }
        let folder = directory.appending(path: sessionId.uuidString, directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    /// Deletes every raw chunk; workout history and labels stay (PRD §16.3).
    public func deleteAll() async throws {
        _ = try await database.writer.write { db in try SensorChunkRecord.deleteAll(db) }
        if FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: directory)
        }
    }
}
