import Foundation
import Observation
import WatchKit
import DomainModels
import Catalog
import SensorCapture

/// Runs a workout on the Watch: lifecycle, manual set logging, motion capture and the
/// local outbox. Every change is written to the durable queue right away, so a crash or
/// a dead battery never loses logged sets (PRD §10.4, FR-002).
@MainActor @Observable
final class WatchWorkoutController {
    private(set) var session: WorkoutSession?
    /// The finished workout, shown on the summary screen.
    private(set) var lastFinished: WorkoutSession?
    /// Exercise the user is working on now.
    var currentExerciseId: UUID?
    private(set) var catalog: [Exercise] = []
    private(set) var exercisesById: [String: Exercise] = [:]
    private(set) var chunkCount = 0
    private(set) var gapCount = 0
    private(set) var pendingWorkouts = 0
    private(set) var queueBytes: Int64 = 0
    var errorMessage: String?
    /// Preferences and the next routine day, from the iPhone.
    private(set) var context: WatchContext

    private let queue: DurableQueue?
    private let health = HealthWorkoutService()
    @ObservationIgnored private let sync = WatchSyncService()
    @ObservationIgnored private var motion: MotionCaptureService?
    @ObservationIgnored private var recorder: SensorRecorder?
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    @ObservationIgnored private var isStarting = false
    /// Time ranges of this workout's chunks, for linking them to sets.
    @ObservationIgnored private var chunkWindows: [SensorWindow] = []
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    var weightUnit: WeightUnit { context.weightUnit }
    private static let contextKey = "sync.watchContext"

    init() {
        do {
            let folder = try FileManager.default
                .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appending(path: "Outbox", directoryHint: .isDirectory)
            queue = try DurableQueue(directory: folder)
        } catch {
            queue = nil
            errorMessage = "Local storage unavailable: \(error.localizedDescription)"
        }
        if let seed = try? ExerciseCatalogSeed.bundled() {
            catalog = seed.exercises.filter(\.isActive).sorted { $0.displayName < $1.displayName }
            exercisesById = Dictionary(uniqueKeysWithValues: seed.exercises.map { ($0.id, $0) })
        }
        context = UserDefaults.standard.data(forKey: Self.contextKey)
            .flatMap { try? SyncEnvelope.decoder.decode(WatchContext.self, from: $0) } ?? WatchContext()
        for exercise in context.customExercises { exercisesById[exercise.id] = exercise }
        motion = MotionCaptureService { [weak self] chunk in
            Task { @MainActor in await self?.received(chunk) }
        }
        sync.onContext = { [weak self] in self?.apply($0) }
        sync.onAck = { [weak self] ack in Task { await self?.apply(ack) } }
        sync.onActivated = { [weak self] in Task { await self?.resendPending() } }
        sync.activate()
    }

    // MARK: Sync

    private func apply(_ new: WatchContext) {
        context = new
        for exercise in new.customExercises { exercisesById[exercise.id] = exercise }
        if let data = try? SyncEnvelope.encoder.encode(new) { UserDefaults.standard.set(data, forKey: Self.contextKey) }
    }

    /// Deletes what the iPhone has committed. The running workout's snapshot stays for recovery.
    private func apply(_ ack: SyncAck) async {
        guard let queue else { return }
        do {
            try await queue.apply(ack, keepingSession: session?.id)
        } catch {
            errorMessage = "Sync cleanup failed: \(error.localizedDescription)"
        }
        await refreshQueueStats()
    }

    private func resendPending() async {
        guard let queue, let outbox = try? await queue.outbox() else { return }
        sync.resend(snapshots: outbox.snapshots, chunks: outbox.chunks) { queue.payloadURL(for: $0) }
    }

    /// The next planned routine day from the iPhone, when the Watch has one.
    var plannedContext: RoutineContext? { context.routineContext }

    func slot(for exercise: WorkoutExercise) -> RoutineSlot? {
        guard let slotId = exercise.slotId, let day = context.day, day.id == session?.dayId else { return nil }
        return day.slots.first { $0.id == slotId }
    }

    /// Planned slots not started yet in this workout.
    var remainingSlots: [RoutineSlot] {
        guard let session, let day = context.day, day.id == session.dayId else { return [] }
        let added = Set(session.exercises.compactMap(\.slotId))
        return day.slots.filter { !added.contains($0.id) }
    }

    // MARK: Launch

    /// Restores an unfinished workout from the outbox and refreshes the sync counters.
    func restore() async {
        guard let queue else { return }
        _ = try? await queue.removeOrphans()
        let snapshots = (try? await queue.snapshots()) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let sessions = snapshots.compactMap { try? decoder.decode(WorkoutSession.self, from: $0.payload) }
        if session == nil, let active = sessions.last(where: { $0.state.isActive }) {
            session = active
            currentExerciseId = active.activeSet?.workoutExerciseId ?? active.exercises.last?.id
            if active.motionStatus == .recording || active.motionStatus == .notStarted {
                let recovered = await health.recover()
                let chunks = (try? await queue.pendingChunks(sessionId: active.id)) ?? []
                chunkCount = chunks.count
                chunkWindows = chunks.map(\.window)
                startMotion(firstChunkIndex: (chunks.map(\.chunkIndex).max() ?? -1) + 1, healthRunning: recovered)
            }
        }
        await refreshQueueStats()
    }

    // MARK: Lifecycle

    /// Starts a free workout, or the planned routine day when `routine` is true.
    func start(routine: Bool = false) async {
        // FR-002: a double tap must not start two workouts across the awaits below.
        guard session == nil, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let now = Date()
        var new = WorkoutSession.start(
            on: .watch, context: routine ? plannedContext : nil, learningState: context.learningState,
            now: now, uptime: ProcessInfo.processInfo.systemUptime
        )
        chunkCount = 0
        gapCount = 0
        chunkWindows = []

        var healthRunning = false
        if !DebugLaunch.skipHealthKit, await health.requestAuthorization() {
            do {
                try await health.start(at: now)
                healthRunning = true
            } catch {
                errorMessage = "Health workout didn't start: \(error.localizedDescription)"
            }
        }
        session = new
        if healthRunning || DebugLaunch.skipHealthKit {
            startMotion(firstChunkIndex: 0, healthRunning: healthRunning)
        } else {
            // FR-001: without a workout session, log manually and record nothing.
            new.motionStatus = .denied
            session = new
        }
        persist()
    }

    func pause() async {
        guard mutate({ try $0.pause() }) else { return }
        health.pause()
        recorder = await motion?.stop()
        persist()
    }

    func resume() async {
        guard mutate({ try $0.resume() }) else { return }
        health.resume()
        if session?.motionStatus == .recording, let recorder, motion?.start(recorder: recorder) != true {
            mutate { $0.motionStatus = .unavailable }
        }
        persist()
    }

    func end() async {
        guard session != nil else { return }
        _ = await motion?.stop()
        recorder = nil
        guard mutate({ try $0.finish() }) else { return }
        await health.end(at: session?.endedAt ?? .now)
        persist()
        await pendingWrite?.value
        lastFinished = session
        session = nil
        currentExerciseId = nil
        await refreshQueueStats()
    }

    func dismissSummary() {
        lastFinished = nil
    }

    // MARK: Logging

    func choose(exercise: Exercise, slot: RoutineSlot? = nil) {
        exercisesById[exercise.id] = exercise
        var id: UUID?
        mutate { id = try $0.addExercise(performedExerciseId: exercise.id, slot: slot) }
        currentExerciseId = id
        persist()
    }

    func select(workoutExercise id: UUID) {
        currentExerciseId = id
    }

    func beginSet() {
        guard let id = currentExerciseId else { return }
        if mutate({ try $0.beginSet(exercise: id, uptime: ProcessInfo.processInfo.systemUptime) }) {
            WKInterfaceDevice.current().play(.start)
            persist()
        }
    }

    func cancelSet() {
        mutate { $0.cancelActiveSet() }
        persist()
    }

    @discardableResult
    func logSet(_ entry: SetEntry) -> Bool {
        guard let id = currentExerciseId, let exercise = session?.exercise(id) else { return false }
        let rest = slot(for: exercise)?.restSeconds
            ?? exercisesById[exercise.performedExerciseId]?.defaultRestSeconds
            ?? context.defaultRestSeconds
        let ok = mutate { try $0.logSet(exercise: id, entry: entry, restSeconds: rest, uptime: ProcessInfo.processInfo.systemUptime) }
        if ok {
            // Chunks sealed while the set was running belong to it too.
            mutate { $0.linkSensorChunks(chunkWindows) }
            WKInterfaceDevice.current().play(.success)
            persist()
        }
        return ok
    }

    func updateRest(_ change: @escaping (inout RestTimer) -> Void) {
        mutate { $0.updateRest(change) }
        persist()
    }

    func skipRest() {
        mutate { $0.skipRest() }
        persist()
    }

    /// Prefill: this workout → last used (from the iPhone's history) → plan.
    func prefill() -> SetEntry {
        guard let id = currentExerciseId, let exercise = session?.exercise(id) else { return SetEntry() }
        var entry = SetPrefill.suggest(
            previousInSession: exercise.sets.last(where: \.isWorkingSet)?.entry,
            lastUsed: context.lastUsed[exercise.performedExerciseId],
            slot: slot(for: exercise),
            exercise: exercisesById[exercise.performedExerciseId]
        )
        if entry.repCount == nil, entry.durationSeconds == nil, exercisesById[exercise.performedExerciseId]?.trackingMode == .repetition {
            entry.repCount = 10
            entry.repCountSource = .planned
        }
        return entry
    }

    func name(_ exerciseId: String) -> String {
        exercisesById[exerciseId]?.displayName ?? exerciseId
    }

    var currentExercise: WorkoutExercise? {
        currentExerciseId.flatMap { session?.exercise($0) }
    }

    // MARK: Internals

    @discardableResult
    private func mutate(_ change: (inout WorkoutSession) throws -> Void) -> Bool {
        guard var copy = session else { return false }
        do {
            try change(&copy)
            session = copy
            return true
        } catch {
            errorMessage = String(describing: error)
            return false
        }
    }

    private func startMotion(firstChunkIndex: Int, healthRunning: Bool) {
        guard let session, let motion else { return }
        guard session.learningState.persistsRawSensorData else {
            mutate { $0.motionStatus = .off }
            return
        }
        let recorder = recorder ?? SensorRecorder(
            sessionId: session.id,
            device: Self.deviceInfo(),
            referenceDate: Date(),
            referenceUptime: ProcessInfo.processInfo.systemUptime,
            firstChunkIndex: firstChunkIndex
        )
        let started = motion.start(recorder: recorder)
        self.recorder = recorder
        mutate { $0.motionStatus = started ? .recording : .unavailable }
    }

    /// Stores the chunk, then links it to every set whose time window it overlaps.
    private func received(_ chunk: SensorChunk) async {
        guard let queue else { return }
        do {
            try await queue.enqueue(chunk)
        } catch {
            errorMessage = "Couldn't store motion data: \(error.localizedDescription)"
            return
        }
        sync.send(chunk.metadata, file: queue.payloadURL(for: chunk.metadata.chunkId))
        chunkCount += 1
        gapCount += chunk.metadata.gapCount
        guard session?.id == chunk.metadata.sessionId else { return }
        chunkWindows.append(chunk.metadata.window)
        mutate { $0.linkSensorChunks([chunk.metadata.window]) }
        persist()
    }

    /// Writes the current snapshot; writes are chained so they land in order.
    private func persist() {
        guard let queue, let snapshot = session, let data = try? encoder.encode(snapshot) else { return }
        let previous = pendingWrite
        pendingWrite = Task {
            await previous?.value
            do {
                let revision = try await queue.saveSnapshot(sessionId: snapshot.id, payload: data)
                self.sync.send(SessionSnapshotMessage(sessionId: snapshot.id, revision: revision, payload: data))
            } catch {
                self.errorMessage = "Couldn't save on Watch: \(error.localizedDescription)"
            }
        }
    }

    private func refreshQueueStats() async {
        guard let queue else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshots = (try? await queue.snapshots()) ?? []
        pendingWorkouts = snapshots.filter { (try? decoder.decode(WorkoutSession.self, from: $0.payload))?.state == .ended }.count
        queueBytes = (try? await queue.usage().bytes) ?? 0
    }

    private static func deviceInfo() -> SensorDeviceInfo {
        let device = WKInterfaceDevice.current()
        let key = "sensor.watchDeviceId"
        let id = UserDefaults.standard.string(forKey: key) ?? {
            let new = UUID().uuidString
            UserDefaults.standard.set(new, forKey: key)
            return new
        }()
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return SensorDeviceInfo(
            watchDeviceId: id,
            watchModel: model,
            watchOSVersion: device.systemVersion,
            wristSide: device.wristLocation == .left ? .left : .right,
            dominantHand: UserDefaults.standard.data(forKey: contextKey)
                .flatMap { try? SyncEnvelope.decoder.decode(WatchContext.self, from: $0) }?.dominantHand
        )
    }
}

/// DEBUG-only launch arguments for headless simulator screenshots.
enum DebugLaunch {
    /// `-uiSkipHealthKit`: start workouts without the HealthKit permission prompt.
    static var skipHealthKit: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-uiSkipHealthKit")
        #else
        false
        #endif
    }

    /// `-uiWatchDemo active|rest|summary`: starts a demo workout with logged sets.
    static var demo: String? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-uiWatchDemo"), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
        #else
        nil
        #endif
    }
}
