import Foundation
import GRDB
import DomainModels

/// Calibration progress and research export (M5, PRD §7.2, §16.3).
public struct CalibrationStore: Sendable {
    public let workouts: WorkoutRepository
    public let chunks: SensorChunkStore

    public init(workouts: WorkoutRepository, chunks: SensorChunkStore) {
        self.workouts = workouts
        self.chunks = chunks
    }

    /// Finished Watch workouts, evaluated against the readiness rules.
    public func report(target: Int, policy: CalibrationPolicy = .default) async throws -> CalibrationReport {
        let sessions = try await workouts.history(limit: 10_000).filter { $0.sourceDevice == .watch }
        let coverage = try await chunks.coverageBySession()
        return CalibrationReport.build(sessions: sessions, coverage: coverage, target: target, policy: policy)
    }

    /// Raw chunks of workouts that no longer exist or were excluded, safe to purge.
    public func unusedChunkSessions() async throws -> [UUID] {
        try await chunks.database.reader.read { db in
            try String.fetchAll(db, sql: """
                SELECT DISTINCT c.sessionId FROM sensor_chunk c
                LEFT JOIN workout_session w ON w.id = c.sessionId
                WHERE w.id IS NULL OR w.excludedFromCalibration = 1
                """).compactMap(UUID.init(uuidString:))
        }
    }

    /// Writes a self-contained research folder: a consistent copy of the database, the
    /// raw chunk files and a README describing the formats. Returns the folder URL.
    public func exportResearchBundle(to parent: URL, now: Date = .now) async throws -> URL {
        let stamp = now.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let folder = parent.appending(path: "FitTrack-research-\(stamp)", directoryHint: .isDirectory)
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path(percentEncoded: false)) { try fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let dbCopy = folder.appending(path: AppDatabase.fileName)
        try await workouts.database.writer.writeWithoutTransaction { db in
            try db.execute(sql: "VACUUM INTO ?", arguments: [dbCopy.path(percentEncoded: false)])
        }
        if fm.fileExists(atPath: chunks.directory.path(percentEncoded: false)) {
            try fm.copyItem(at: chunks.directory, to: folder.appending(path: "SensorChunks", directoryHint: .isDirectory))
        }
        try Self.readme.write(to: folder.appending(path: "README.txt"), atomically: true, encoding: .utf8)
        return folder
    }

    static let readme = """
    FitTrack research export
    ========================

    workout.sqlite
      training_label    one row per set: exerciseId (label), windowStart/windowEnd on the Watch's
                        monotonic clock (seconds since boot), reps, load, side, labelStatus,
                        sensorChunkIds (JSON). Use labelStatus = 'confirmed' and isWarmup = 0
                        and excludedFromCalibration = 0 for training.
      sensor_chunk      chunk index: sessionId, chunkIndex, startTimestamp/endTimestamp (same clock),
                        sampleCount, actualRateHz, gapCount, sha256, relativePath, metadata (JSON).
      workout_session / workout_exercise / workout_set / exercise: full history and catalogue.

    SensorChunks/<sessionId>/<chunkId>.ftmc
      Raw DEFLATE stream (Python: zlib.decompress(data, -15)). After decompression, little-endian:
        "FTMC" | UInt16 version (1) | UInt16 scalars per sample (13) | UInt32 sample count
        then per sample: Float64 timestamp, 13 x Float32:
        user_accel xyz (g), gravity xyz (g), gyro xyz (rad/s), attitude quaternion wxyz.
      Verify each file against sensor_chunk.sha256 (SHA-256 of the compressed bytes).
      Timestamps are the delivered Core Motion timestamps; never assume a perfect 50 Hz grid.
      tools/read_ftmc.py in the FitTrack repository reads these files (standard library only).
    """
}
