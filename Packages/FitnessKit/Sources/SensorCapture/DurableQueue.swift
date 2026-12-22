import Foundation

public enum DurableQueueError: Error, Equatable {
    /// A chunk with this id is already queued with different bytes.
    case conflictingChunk(UUID)
    case checksumMismatch(UUID)
    case missingPayload(UUID)
}

/// The Watch's local outbox (PRD §10.4 steps 3–7).
///
/// Everything here survives app termination. Nothing is deleted until the iPhone
/// acknowledges it, and every operation is idempotent by id.
///
/// Layout under `directory`:
/// - `chunks/<chunkId>.ftmc`  payload, written first
/// - `chunks/<chunkId>.json`  metadata, written last; its presence marks the chunk complete
/// - `sessions/<sessionId>.json`  latest workout snapshot with a revision number
public actor DurableQueue {
    public struct Snapshot: Sendable, Equatable, Codable {
        public var sessionId: UUID
        /// Increases on every save; an acknowledgement only clears revisions it has seen.
        public var revision: Int
        public var savedAt: Date
        public var payload: Data
    }

    public struct Usage: Sendable, Equatable {
        public var chunkCount: Int
        public var snapshotCount: Int
        public var bytes: Int64
    }

    public nonisolated let directory: URL
    private let fileManager = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL) throws {
        self.directory = directory
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
        for sub in ["chunks", "sessions"] {
            try FileManager.default.createDirectory(
                at: directory.appending(path: sub, directoryHint: .isDirectory),
                withIntermediateDirectories: true
            )
        }
    }

    static func payloadPath(for chunkId: UUID) -> String { "chunks/\(chunkId.uuidString).ftmc" }
    static func metadataPath(for chunkId: UUID) -> String { "chunks/\(chunkId.uuidString).json" }
    static func snapshotPath(for sessionId: UUID) -> String { "sessions/\(sessionId.uuidString).json" }

    private func url(_ relative: String) -> URL { directory.appending(path: relative) }

    // MARK: Chunks

    /// Stores a chunk. Returns false when the identical chunk was already queued.
    @discardableResult
    public func enqueue(_ chunk: SensorChunk) throws -> Bool {
        let id = chunk.metadata.chunkId
        if let existing = try? metadata(id) {
            guard existing.sha256 == chunk.metadata.sha256 else { throw DurableQueueError.conflictingChunk(id) }
            return false
        }
        try chunk.payload.write(to: url(Self.payloadPath(for: id)), options: .atomic)
        try encoder.encode(chunk.metadata).write(to: url(Self.metadataPath(for: id)), options: .atomic)
        return true
    }

    /// Complete, unacknowledged chunks ordered by session start then chunk index.
    public func pendingChunks(sessionId: UUID? = nil) throws -> [ChunkMetadata] {
        let names = try fileManager.contentsOfDirectory(atPath: url("chunks").path(percentEncoded: false))
        let all = names
            .filter { $0.hasSuffix(".json") }
            .compactMap { UUID(uuidString: String($0.dropLast(5))) }
            .compactMap { try? metadata($0) }
            .filter { sessionId == nil || $0.sessionId == sessionId }
        return all.sorted {
            ($0.sessionId.uuidString, $0.chunkIndex) < ($1.sessionId.uuidString, $1.chunkIndex)
        }
    }

    /// Payload bytes, verified against the stored checksum.
    public func payload(for chunkId: UUID) throws -> Data {
        let meta = try metadata(chunkId)
        guard let data = try? Data(contentsOf: url(Self.payloadPath(for: chunkId))) else {
            throw DurableQueueError.missingPayload(chunkId)
        }
        guard ChunkCodec.sha256Hex(data) == meta.sha256 else { throw DurableQueueError.checksumMismatch(chunkId) }
        return data
    }

    /// File URL of a chunk's payload, for `WCSession.transferFile`.
    public nonisolated func payloadURL(for chunkId: UUID) -> URL {
        directory.appending(path: Self.payloadPath(for: chunkId))
    }

    /// Deletes acknowledged chunks. Unknown ids are ignored, so repeated acks are harmless.
    public func acknowledgeChunks(_ ids: [UUID]) throws {
        for id in ids {
            // Metadata first: a half-deleted chunk then looks incomplete, never complete-without-payload.
            try removeIfPresent(Self.metadataPath(for: id))
            try removeIfPresent(Self.payloadPath(for: id))
        }
    }

    /// Removes payload files whose metadata was never written (interrupted enqueue).
    @discardableResult
    public func removeOrphans() throws -> Int {
        let names = try fileManager.contentsOfDirectory(atPath: url("chunks").path(percentEncoded: false))
        let complete = Set(names.filter { $0.hasSuffix(".json") }.map { $0.dropLast(5) })
        var removed = 0
        for name in names where name.hasSuffix(".ftmc") && !complete.contains(name.dropLast(5)) {
            try removeIfPresent("chunks/\(name)")
            removed += 1
        }
        return removed
    }

    private func metadata(_ id: UUID) throws -> ChunkMetadata {
        try decoder.decode(ChunkMetadata.self, from: Data(contentsOf: url(Self.metadataPath(for: id))))
    }

    // MARK: Session snapshots

    /// Saves the latest snapshot of a session, replacing any older one. Returns its revision.
    @discardableResult
    public func saveSnapshot(sessionId: UUID, payload: Data, now: Date = .now) throws -> Int {
        let revision = ((try? snapshot(sessionId))?.revision ?? 0) + 1
        let snapshot = Snapshot(sessionId: sessionId, revision: revision, savedAt: now, payload: payload)
        try encoder.encode(snapshot).write(to: url(Self.snapshotPath(for: sessionId)), options: .atomic)
        return revision
    }

    public func snapshot(_ sessionId: UUID) throws -> Snapshot {
        try decoder.decode(Snapshot.self, from: Data(contentsOf: url(Self.snapshotPath(for: sessionId))))
    }

    public func snapshots() throws -> [Snapshot] {
        try fileManager.contentsOfDirectory(atPath: url("sessions").path(percentEncoded: false))
            .filter { $0.hasSuffix(".json") }
            .compactMap { UUID(uuidString: String($0.dropLast(5))) }
            .compactMap { try? snapshot($0) }
            .sorted { $0.savedAt < $1.savedAt }
    }

    /// Deletes the snapshot only if nothing newer was saved after `revision` was sent.
    @discardableResult
    public func acknowledgeSnapshot(sessionId: UUID, revision: Int) throws -> Bool {
        guard let current = try? snapshot(sessionId), current.revision <= revision else { return false }
        try removeIfPresent(Self.snapshotPath(for: sessionId))
        return true
    }

    // MARK: Usage

    public func usage() throws -> Usage {
        var bytes: Int64 = 0
        var chunks = 0
        var snapshots = 0
        for (sub, ext) in [("chunks", ".ftmc"), ("chunks", ".json"), ("sessions", ".json")] {
            let folder = url(sub)
            for name in try fileManager.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) where name.hasSuffix(ext) {
                let size = (try? fileManager.attributesOfItem(atPath: folder.appending(path: name).path(percentEncoded: false))[.size] as? NSNumber)??.int64Value ?? 0
                bytes += size
                if sub == "chunks" && ext == ".json" { chunks += 1 }
                if sub == "sessions" { snapshots += 1 }
            }
        }
        return Usage(chunkCount: chunks, snapshotCount: snapshots, bytes: bytes)
    }

    private func removeIfPresent(_ relative: String) throws {
        let target = url(relative)
        guard fileManager.fileExists(atPath: target.path(percentEncoded: false)) else { return }
        try fileManager.removeItem(at: target)
    }
}
