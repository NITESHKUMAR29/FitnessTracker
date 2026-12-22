import Foundation
import Testing
import GRDB
import DomainModels
import SensorCapture
@testable import Storage

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// TEST-ONLY MOCK: synthetic motion and an in-memory "radio" between a Watch queue and the
/// iPhone inbox. Nothing here is used by the apps.
private struct SyncHarness {
    let queue: DurableQueue
    let inbox: SyncInbox
    let database: AppDatabase
    var recorder: SensorRecorder
    var session: WorkoutSession
    var exerciseId: UUID
    var clock: Double = 1000
    var sentChunks = 0
    var windows: [SensorWindow] = []

    init() throws {
        let tmp = FileManager.default.temporaryDirectory.appending(path: "fittrack-sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        queue = try DurableQueue(directory: tmp.appending(path: "watch"))
        database = try AppDatabase.inMemory()
        try CatalogSeeder(database: database).syncBundledCatalog()
        inbox = SyncInbox(workouts: WorkoutRepository(database: database),
                          chunks: SensorChunkStore(database: database, directory: tmp.appending(path: "phone")))
        session = WorkoutSession.start(on: .watch, now: t0, uptime: 1000)
        exerciseId = try session.addExercise(performedExerciseId: "barbell_back_squat", now: t0)
        recorder = SensorRecorder(
            sessionId: session.id,
            device: SensorDeviceInfo(watchDeviceId: "mock", watchModel: "mock", watchOSVersion: "26", wristSide: .left, dominantHand: .right),
            referenceDate: t0, referenceUptime: 1000
        )
    }

    /// Simulates `seconds` of training: motion samples, then one logged set.
    mutating func trainSet(seconds: Double = 25) async throws {
        let start = clock
        try session.beginSet(exercise: exerciseId, now: t0.addingTimeInterval(start - 1000), uptime: start)
        let count = Int(seconds * 50)
        let samples = (0..<count).map { i in
            MotionSample(timestamp: start + Double(i) / 50, userAcceleration: Vector3(Float(i % 7), 0, 0),
                         gravity: Vector3(0, 0, -1), rotationRate: .zero, attitude: .identity)
        }
        for chunk in try recorder.append(samples) {
            try await queue.enqueue(chunk)
            windows.append(chunk.metadata.window)
            sentChunks += 1
        }
        clock = start + seconds
        try session.logSet(exercise: exerciseId, entry: SetEntry(repCount: 5, load: SetLoad(value: 100, unit: .kg, semantics: .totalExternal)),
                           now: t0.addingTimeInterval(clock - 1000), uptime: clock)
        // Same as the Watch app: link chunks sealed during the set.
        session.linkSensorChunks(windows, now: t0.addingTimeInterval(clock - 1000))
        try await snapshot()
    }

    mutating func end() async throws {
        if let last = try recorder.flush() {
            try await queue.enqueue(last)
            windows.append(last.metadata.window)
            sentChunks += 1
            session.linkSensorChunks(windows, now: t0.addingTimeInterval(clock - 1000))
        }
        try session.finish(now: t0.addingTimeInterval(clock - 1000 + 60))
        try await snapshot()
    }

    func snapshot() async throws {
        try await queue.saveSnapshot(sessionId: session.id, payload: SyncEnvelope.encoder.encode(session), now: session.updatedAt)
    }

    /// Sends everything pending. Items in `drop` are lost in transit; `loseAck` loses the reply.
    @discardableResult
    func sync(dropEvery n: Int? = nil, loseAck: Bool = false) async throws -> SyncAck {
        let (snapshots, chunks) = try await queue.outbox()
        var ack = SyncAck()
        for (i, message) in snapshots.enumerated() where n.map({ i % $0 != 0 }) ?? true {
            ack.sessions.append(try await inbox.receive(message))
        }
        for (i, meta) in chunks.enumerated() where n.map({ i % $0 != 0 }) ?? true {
            ack.chunkIds.append(try await inbox.receive(meta, file: queue.payloadURL(for: meta.chunkId)))
        }
        if !loseAck {
            try await queue.apply(ack, keepingSession: session.state.isActive ? session.id : nil)
        }
        return ack
    }

    func phoneChunkCount() async throws -> Int {
        try await database.reader.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sensor_chunk") ?? 0 }
    }
}

@Suite("Watch ↔ iPhone sync")
struct SyncTests {
    @Test func disconnectMidSessionThenReconnectLosesNothingAndDuplicatesNothing() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.trainSet()
        try await h.sync(dropEvery: 2)               // flaky link: half the items are lost
        try await h.trainSet()                        // disconnected: nothing sent
        try await h.trainSet()
        try await h.sync(loseAck: true)               // iPhone commits, but the acks never arrive
        try await h.end()
        try await h.sync()                            // reconnect: everything is resent
        try await h.sync()                            // and a spare retry is harmless

        let phone = try #require(try await h.inbox.workouts.session(id: h.session.id))
        #expect(phone.state == .ended)
        #expect(phone.allSets.count == 4)
        #expect(phone.sourceDevice == .watch)
        #expect(try await h.phoneChunkCount() == h.sentChunks)
        let chunks = try await h.inbox.chunks.chunks(sessionId: h.session.id)
        #expect(chunks.map(\.chunkIndex) == Array(0..<h.sentChunks))
        // Watch outbox is empty only after acknowledgement.
        let (snapshots, pending) = try await h.queue.outbox()
        #expect(snapshots.isEmpty)
        #expect(pending.isEmpty)
    }

    @Test func activeSnapshotStaysOnWatchForCrashRecovery() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.sync()
        // Chunks are released, the running workout's snapshot is kept.
        let (snapshots, chunks) = try await h.queue.outbox()
        #expect(snapshots.count == 1)
        #expect(chunks.isEmpty)
        #expect(try await h.inbox.workouts.session(id: h.session.id)?.state == .recording)
    }

    @Test func corruptedChunkIsNotAcknowledged() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        let meta = try #require(try await h.queue.pendingChunks().first)
        let bad = FileManager.default.temporaryDirectory.appending(path: "bad-\(UUID().uuidString).ftmc")
        try Data("garbage".utf8).write(to: bad)
        await #expect(throws: SensorChunkError.checksumMismatch(meta.chunkId)) {
            _ = try await h.inbox.receive(meta, file: bad)
        }
        #expect(try await h.phoneChunkCount() == 0)
    }

    @Test func iPhoneEditWinsOverOlderWatchSnapshot() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.end()
        let old = try #require(try await h.queue.outbox().snapshots.first)
        try await h.sync()
        // The user corrects the set on the iPhone after sync.
        var edited = try #require(try await h.inbox.workouts.session(id: h.session.id))
        try edited.updateSet(edited.allSets[0].id, entry: SetEntry(repCount: 6), now: Date())
        try await h.inbox.workouts.save(edited)
        // A late duplicate of the Watch snapshot is acknowledged but changes nothing.
        let ack = try await h.inbox.receive(old)
        #expect(ack.revision == old.revision)
        #expect(try await h.inbox.workouts.session(id: h.session.id)?.allSets[0].entry.repCount == 6)
    }

    @Test func chunksMayArriveBeforeTheirWorkout() async throws {
        var h = try SyncHarness()
        try await h.trainSet(seconds: 30)
        let chunks = try await h.queue.pendingChunks()
        for meta in chunks { _ = try await h.inbox.receive(meta, file: h.queue.payloadURL(for: meta.chunkId)) }
        #expect(try await h.inbox.workouts.session(id: h.session.id) == nil)
        #expect(try await h.phoneChunkCount() == chunks.count)
        try await h.sync()
        #expect(try await h.inbox.workouts.session(id: h.session.id) != nil)
        let coverage = try await h.inbox.chunks.coverage(sessionId: h.session.id)
        #expect(coverage.chunkCount == chunks.count)
        #expect(abs(coverage.meanRateHz - 50) < 0.01)
    }

    @Test func finishedWatchWorkoutAdvancesRoutineOnce() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.end()
        try await h.sync(loseAck: true)
        try await h.sync()
        let uses = try await h.database.reader.read { db in
            try Int.fetchOne(db, sql: "SELECT useCount FROM exercise_usage WHERE exerciseId = 'barbell_back_squat'")
        }
        #expect(uses == 1)
    }

    @Test func storedChunkDecodesToOriginalSamples() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.sync()
        let meta = try #require(try await h.inbox.chunks.chunks(sessionId: h.session.id).first)
        let samples = try await h.inbox.chunks.samples(chunkId: meta.chunkId)
        #expect(samples.count == meta.sampleCount)
        #expect(samples.first?.timestamp == meta.startTimestamp)
    }

    @Test func deleteRemovesRawChunks() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.sync()
        try await h.inbox.chunks.deleteChunks(sessionId: h.session.id)
        #expect(try await h.phoneChunkCount() == 0)
        #expect(try await h.inbox.chunks.usage().bytes == 0)
    }
}

@Suite("Sync envelope")
struct SyncEnvelopeTests {
    @Test func roundTripAndVersionCheck() throws {
        let ack = SyncAck(chunkIds: [UUID()], sessions: [.init(sessionId: UUID(), revision: 3)])
        let dict = try SyncEnvelope.encode(.ack, ack)
        #expect(try SyncEnvelope.kind(of: dict) == .ack)
        #expect(try SyncEnvelope.decode(SyncAck.self, from: dict) == ack)
        var future = dict
        future["v"] = 99
        #expect(throws: SyncError.unsupportedVersion(99)) { try SyncEnvelope.kind(of: future) }
        #expect(throws: SyncError.malformed) { try SyncEnvelope.kind(of: ["kind": "ack"]) }
    }

    @Test func contextCarriesPlannedDay() throws {
        let day = RoutineDay(name: "Push", slots: [RoutineSlot(exerciseId: "barbell_bench_press")])
        let context = WatchContext(weightUnit: .lb, routineId: "r1", routineName: "PPL", day: day,
                                   lastUsed: ["barbell_bench_press": SetEntry(repCount: 8)])
        let decoded = try SyncEnvelope.decode(WatchContext.self, from: SyncEnvelope.encode(.context, context))
        #expect(decoded.weightUnit == .lb)
        #expect(decoded.routineContext?.day.name == "Push")
        #expect(decoded.lastUsed["barbell_bench_press"]?.repCount == 8)
    }
}

@Suite("Calibration store")
struct CalibrationStoreTests {
    @Test func reviewPersistsAndTrainingLabelViewIsQueryable() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.trainSet()
        try await h.end()
        try await h.sync()

        var stored = try #require(try await h.inbox.workouts.session(id: h.session.id))
        try stored.setLabelStatus(.uncertain, for: stored.allSets[1].id)
        try await h.inbox.workouts.save(stored)
        #expect(try await h.inbox.workouts.session(id: h.session.id)?.allSets[1].labelStatus == .uncertain)

        struct LabelRow: Sendable { var exerciseId: String; var start: Double; var end: Double; var status: String; var chunks: String }
        let rows = try await h.database.reader.read { db in
            try Row.fetchAll(db, sql: "SELECT exerciseId, windowStart, windowEnd, labelStatus, sensorChunkIds FROM training_label ORDER BY windowStart")
                .map { LabelRow(exerciseId: $0["exerciseId"], start: $0["windowStart"], end: $0["windowEnd"], status: $0["labelStatus"], chunks: $0["sensorChunkIds"]) }
        }
        #expect(rows.count == 2)
        #expect(rows[0].exerciseId == "barbell_back_squat")
        #expect(rows[0].start == 1000)
        #expect(rows[0].end == 1025)
        #expect(rows[1].status == "uncertain")
        // Every labeled window points at chunks that exist on the iPhone.
        let ids = try JSONDecoder().decode([UUID].self, from: Data(rows[0].chunks.utf8))
        let stored0 = try await h.inbox.chunks.chunks(sessionId: h.session.id).map(\.chunkId)
        #expect(!ids.isEmpty && Set(ids).isSubset(of: Set(stored0)))
    }

    @Test func reportCountsOnlyWatchWorkouts() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.end()
        try await h.sync()
        let store = CalibrationStore(workouts: h.inbox.workouts, chunks: h.inbox.chunks)
        let report = try await store.report(target: 15)
        #expect(report.sessions.count == 1)
        // A 1-minute demo session is too short to count.
        #expect(report.validSessionCount == 0)
        #expect(report.sessions[0].issues.contains(.tooShort(minutes: 1)))
    }

    @Test func researchExportContainsDatabaseChunksAndReadme() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.end()
        try await h.sync()
        let store = CalibrationStore(workouts: h.inbox.workouts, chunks: h.inbox.chunks)
        let out = FileManager.default.temporaryDirectory.appending(path: "export-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = try await store.exportResearchBundle(to: out)
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: folder.appending(path: "README.txt").path(percentEncoded: false)))
        let copy = try DatabaseQueue(path: folder.appending(path: "workout.sqlite").path(percentEncoded: false))
        let labels = try await copy.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM training_label") }
        #expect(labels == 1)
        let files = try fm.contentsOfDirectory(atPath: folder.appending(path: "SensorChunks/\(h.session.id.uuidString)").path(percentEncoded: false))
        #expect(files.count == h.sentChunks)
    }

    @Test func orphanedChunksAreFoundForPurge() async throws {
        var h = try SyncHarness()
        try await h.trainSet()
        try await h.sync()
        try await h.inbox.workouts.delete(id: h.session.id)
        let store = CalibrationStore(workouts: h.inbox.workouts, chunks: h.inbox.chunks)
        #expect(try await store.unusedChunkSessions() == [h.session.id])
    }
}
