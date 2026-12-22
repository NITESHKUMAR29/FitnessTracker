import Foundation

// Workout log entities (PRD §12, §13.3, §14.2, §14.4).
// Manual input is the source of truth; nothing here is inferred from motion.

public enum SourceDevice: String, ExerciseVocabulary {
    case watch
    case iphone

    public var displayName: String {
        switch self {
        case .watch: "Apple Watch"
        case .iphone: "iPhone"
        }
    }
}

/// Which side a set was performed on (PRD §12.4).
public enum SetSide: String, ExerciseVocabulary {
    case both, left, right, alternating, unknown

    public var displayName: String { Self.label(from: rawValue) }

    /// Sensible default for an exercise's laterality. Unknown is preferred over a guess.
    public static func `default`(for laterality: Laterality) -> SetSide {
        switch laterality {
        case .bilateral: .both
        case .alternating: .alternating
        case .unilateral, .bilateralOrUnilateral, .notApplicable: .unknown
        }
    }
}

public enum SetCompletion: String, ExerciseVocabulary {
    case completed, partial, failed, skipped

    public var displayName: String { Self.label(from: rawValue) }
}

/// Where a value came from (PRD §13.3). Manual labels always outrank predictions.
public enum ValueProvenance: String, ExerciseVocabulary {
    case userConfirmed = "user_confirmed"
    case planned
    case lastUsed = "last_used"
    case predicted

    public var displayName: String {
        switch self {
        case .userConfirmed: "Logged"
        case .planned: "Planned"
        case .lastUsed: "Last used"
        case .predicted: "Suggested"
        }
    }
}

/// Why an exercise is in the workout.
public enum ExerciseProvenance: String, ExerciseVocabulary {
    /// The routine slot's planned exercise.
    case planned
    /// An alternative or other exercise performed in place of a planned one.
    case substituted
    /// Added freely, not tied to a routine slot.
    case added

    public var displayName: String { Self.label(from: rawValue) }
}

/// State of wrist-motion capture for a session. Shown to the user; never blocks logging.
public enum MotionCaptureStatus: String, ExerciseVocabulary {
    case notStarted = "not_started"
    case recording
    /// Hardware or simulator without device motion.
    case unavailable
    /// HealthKit or motion permission denied: manual-only mode (FR-001).
    case denied
    /// Locked inference mode, or the session was logged on iPhone.
    case off

    public var displayName: String {
        switch self {
        case .notStarted: "Not started"
        case .recording: "Recording motion"
        case .unavailable: "Motion unavailable"
        case .denied: "Manual only"
        case .off: "Motion off"
        }
    }
}

public struct SetLoad: Codable, Sendable, Hashable {
    public var value: Double
    public var unit: WeightUnit
    public var semantics: LoadSemantics
    public var provenance: ValueProvenance

    public init(value: Double, unit: WeightUnit, semantics: LoadSemantics, provenance: ValueProvenance = .userConfirmed) {
        self.value = value
        self.unit = unit
        self.semantics = semantics
        self.provenance = provenance
    }

    public init(target: TargetLoad) {
        self.init(value: target.value, unit: target.unit, semantics: target.semantics, provenance: .planned)
    }

    public static let validValues = 0.0...2000.0

    public var displayText: String {
        let number = value.formatted(.number.precision(.fractionLength(0...2)))
        return "\(number) \(unit.displayName)"
    }
}

/// What the user enters for one set. Also used for prefill suggestions.
public struct SetEntry: Codable, Sendable, Hashable {
    public var repCount: Int?
    public var repCountSource: ValueProvenance?
    public var repCountMeaning: RepCountMeaning?
    public var durationSeconds: Int?
    public var load: SetLoad?
    public var side: SetSide
    public var completion: SetCompletion
    public var isWarmup: Bool
    public var notes: String?

    public init(
        repCount: Int? = nil,
        repCountSource: ValueProvenance? = nil,
        repCountMeaning: RepCountMeaning? = nil,
        durationSeconds: Int? = nil,
        load: SetLoad? = nil,
        side: SetSide = .both,
        completion: SetCompletion = .completed,
        isWarmup: Bool = false,
        notes: String? = nil
    ) {
        self.repCount = repCount
        self.repCountSource = repCount == nil ? nil : (repCountSource ?? .userConfirmed)
        self.repCountMeaning = repCountMeaning
        self.durationSeconds = durationSeconds
        self.load = load
        self.side = side
        self.completion = completion
        self.isWarmup = isWarmup
        self.notes = notes
    }

    public static let validReps = 0...1000
    public static let validDuration = 1...86_400

    public enum Issue: Error, Sendable, Hashable {
        case repsOutOfRange
        case durationOutOfRange
        case loadOutOfRange
        case nothingRecorded
    }

    public func validate() -> [Issue] {
        var issues: [Issue] = []
        if let repCount, !Self.validReps.contains(repCount) { issues.append(.repsOutOfRange) }
        if let durationSeconds, !Self.validDuration.contains(durationSeconds) { issues.append(.durationOutOfRange) }
        if let load, !(load.value.isFinite && SetLoad.validValues.contains(load.value)) { issues.append(.loadOutOfRange) }
        if repCount == nil, durationSeconds == nil, completion == .completed { issues.append(.nothingRecorded) }
        return issues
    }

    /// The entry as the user logged it: every shown value now counts as confirmed.
    public func confirmed() -> SetEntry {
        var copy = self
        if copy.repCount != nil { copy.repCountSource = .userConfirmed }
        copy.load?.provenance = .userConfirmed
        let trimmed = copy.notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.notes = trimmed?.isEmpty == false ? trimmed : nil
        return copy
    }
}

public struct WorkoutSet: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// 0-based position within its exercise; recomputed after deletes.
    public var setIndex: Int
    public var startedAt: Date?
    public var endedAt: Date
    /// Milliseconds since the session's monotonic start, for pairing with sensor chunks.
    public var startOffsetMs: Int?
    public var endOffsetMs: Int?
    public var entry: SetEntry
    public var sensorChunkIds: [UUID]
    /// Review of this set as a training label (PRD §3.2 step 4). Manual sets start confirmed.
    public var labelStatus: LabelStatus

    public init(
        id: UUID = UUID(),
        setIndex: Int,
        startedAt: Date?,
        endedAt: Date,
        startOffsetMs: Int?,
        endOffsetMs: Int?,
        entry: SetEntry,
        sensorChunkIds: [UUID] = [],
        labelStatus: LabelStatus = .confirmed
    ) {
        self.id = id
        self.setIndex = setIndex
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.startOffsetMs = startOffsetMs
        self.endOffsetMs = endOffsetMs
        self.entry = entry
        self.sensorChunkIds = sensorChunkIds
        self.labelStatus = labelStatus
    }

    // Fields added after M3 are optional in stored JSON (Watch snapshots, older rows).
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        setIndex = try c.decode(Int.self, forKey: .setIndex)
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        endedAt = try c.decode(Date.self, forKey: .endedAt)
        startOffsetMs = try c.decodeIfPresent(Int.self, forKey: .startOffsetMs)
        endOffsetMs = try c.decodeIfPresent(Int.self, forKey: .endOffsetMs)
        entry = try c.decode(SetEntry.self, forKey: .entry)
        sensorChunkIds = try c.decodeIfPresent([UUID].self, forKey: .sensorChunkIds) ?? []
        labelStatus = try c.decodeIfPresent(LabelStatus.self, forKey: .labelStatus) ?? .confirmed
    }

    public var isWorkingSet: Bool { !entry.isWarmup && entry.completion != .skipped }

    /// Usable as a supervised example: a confirmed working set with a timed sensor window.
    public var isTrainingLabel: Bool {
        isWorkingSet && labelStatus == .confirmed && startOffsetMs != nil && endOffsetMs != nil && !sensorChunkIds.isEmpty
    }
}

public struct WorkoutExercise: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var orderIndex: Int
    /// The routine's planned exercise for this slot, when there was one.
    public var plannedExerciseId: String?
    /// What the user actually did. Always set.
    public var performedExerciseId: String
    /// Routine slot reference. No foreign key: routine edits replace slots.
    public var slotId: String?
    public var provenance: ExerciseProvenance
    public var supersetGroupId: String?
    public var notes: String?
    public var sets: [WorkoutSet]

    public init(
        id: UUID = UUID(),
        orderIndex: Int,
        plannedExerciseId: String?,
        performedExerciseId: String,
        slotId: String?,
        provenance: ExerciseProvenance,
        supersetGroupId: String? = nil,
        notes: String? = nil,
        sets: [WorkoutSet] = []
    ) {
        self.id = id
        self.orderIndex = orderIndex
        self.plannedExerciseId = plannedExerciseId
        self.performedExerciseId = performedExerciseId
        self.slotId = slotId
        self.provenance = provenance
        self.supersetGroupId = supersetGroupId
        self.notes = notes
        self.sets = sets
    }
}

/// Whether a set's label may be used for training.
public enum LabelStatus: String, ExerciseVocabulary {
    case confirmed
    /// The user isn't sure the label or the timing is right: kept, not trained on.
    case uncertain
    /// Wrong or unusable segment: never trained on.
    case excluded

    public var displayName: String { Self.label(from: rawValue) }
}

/// A sensor chunk's id and monotonic time range.
public struct SensorWindow: Sendable, Hashable, Codable {
    public var id: UUID
    public var start: Double
    public var end: Double

    public init(id: UUID, start: Double, end: Double) {
        self.id = id
        self.start = start
        self.end = end
    }
}

public struct WorkoutPause: Codable, Sendable, Hashable {
    public var startedAt: Date
    public var endedAt: Date?

    public init(startedAt: Date, endedAt: Date? = nil) {
        self.startedAt = startedAt
        self.endedAt = endedAt
    }
}

/// A set the user has started but not logged yet.
public struct ActiveSet: Codable, Sendable, Hashable {
    public var workoutExerciseId: UUID
    public var startedAt: Date
    public var startOffsetMs: Int?

    public init(workoutExerciseId: UUID, startedAt: Date, startOffsetMs: Int?) {
        self.workoutExerciseId = workoutExerciseId
        self.startedAt = startedAt
        self.startOffsetMs = startOffsetMs
    }
}

/// Rest countdown (PRD §12.3). Reaching zero is only a prompt: nothing happens automatically.
public struct RestTimer: Codable, Sendable, Hashable {
    public var durationSeconds: Int
    public var startedAt: Date
    public var pausedAt: Date?
    /// Paused time before the current pause.
    public var pausedSeconds: TimeInterval
    /// The set this rest follows.
    public var afterSetId: UUID?

    public init(durationSeconds: Int, startedAt: Date, afterSetId: UUID? = nil) {
        self.durationSeconds = RestDuration.clamped(durationSeconds)
        self.startedAt = startedAt
        self.pausedAt = nil
        self.pausedSeconds = 0
        self.afterSetId = afterSetId
    }

    public var isPaused: Bool { pausedAt != nil }

    public func elapsed(at now: Date) -> TimeInterval {
        let end = pausedAt ?? now
        return max(0, end.timeIntervalSince(startedAt) - pausedSeconds)
    }

    /// Seconds left; negative once the rest has run over.
    public func remaining(at now: Date) -> TimeInterval {
        TimeInterval(durationSeconds) - elapsed(at: now)
    }

    public func isFinished(at now: Date) -> Bool { remaining(at: now) <= 0 }

    public mutating func pause(at now: Date) {
        guard pausedAt == nil else { return }
        pausedAt = now
    }

    public mutating func resume(at now: Date) {
        guard let pausedAt else { return }
        pausedSeconds += max(0, now.timeIntervalSince(pausedAt))
        self.pausedAt = nil
    }

    /// +15 / +30 buttons; negative values shorten the rest, never below zero.
    public mutating func add(seconds: Int) {
        durationSeconds = RestDuration.clamped(durationSeconds + seconds)
    }

    /// Edit the total rest length.
    public mutating func setDuration(_ seconds: Int) {
        durationSeconds = RestDuration.clamped(seconds)
    }
}

public enum WorkoutError: Error, Sendable, Hashable {
    case invalidTransition(from: WorkoutLifecycleState, to: WorkoutLifecycleState)
    case notEditable
    case unknownExercise(UUID)
    case unknownSet(UUID)
    case setInProgress
    case invalidEntry([SetEntry.Issue])
}

/// One workout (PRD §14.2 WorkoutSession), with all its exercises and sets.
public struct WorkoutSession: Codable, Sendable, Hashable, Identifiable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var sourceDevice: SourceDevice
    public var startedAt: Date
    public var endedAt: Date?
    /// Recording device's monotonic clock (seconds since boot) at start. Device-local.
    public var startUptime: Double?
    public var state: WorkoutLifecycleState
    public var routineId: String?
    public var routineName: String?
    public var dayId: String?
    public var dayName: String?
    public var learningState: LearningState
    public var motionStatus: MotionCaptureStatus
    public var pauses: [WorkoutPause]
    public var exercises: [WorkoutExercise]
    public var activeSet: ActiveSet?
    public var restTimer: RestTimer?
    public var notes: String?
    /// The user removed this workout from calibration (it stays in History).
    public var excludedFromCalibration: Bool
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        sourceDevice: SourceDevice,
        startedAt: Date,
        startUptime: Double?,
        state: WorkoutLifecycleState = .recording,
        context: RoutineContext? = nil,
        learningState: LearningState = .calibration,
        motionStatus: MotionCaptureStatus = .notStarted
    ) {
        schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.sourceDevice = sourceDevice
        self.startedAt = startedAt
        self.startUptime = startUptime
        self.state = state
        routineId = context?.routineId
        routineName = context?.routineName
        dayId = context?.day.id
        dayName = context?.day.name
        self.learningState = learningState
        self.motionStatus = motionStatus
        pauses = []
        exercises = []
        excludedFromCalibration = false
        updatedAt = startedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        id = try c.decode(UUID.self, forKey: .id)
        sourceDevice = try c.decode(SourceDevice.self, forKey: .sourceDevice)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        startUptime = try c.decodeIfPresent(Double.self, forKey: .startUptime)
        state = try c.decode(WorkoutLifecycleState.self, forKey: .state)
        routineId = try c.decodeIfPresent(String.self, forKey: .routineId)
        routineName = try c.decodeIfPresent(String.self, forKey: .routineName)
        dayId = try c.decodeIfPresent(String.self, forKey: .dayId)
        dayName = try c.decodeIfPresent(String.self, forKey: .dayName)
        learningState = try c.decode(LearningState.self, forKey: .learningState)
        motionStatus = try c.decode(MotionCaptureStatus.self, forKey: .motionStatus)
        pauses = try c.decodeIfPresent([WorkoutPause].self, forKey: .pauses) ?? []
        exercises = try c.decodeIfPresent([WorkoutExercise].self, forKey: .exercises) ?? []
        activeSet = try c.decodeIfPresent(ActiveSet.self, forKey: .activeSet)
        restTimer = try c.decodeIfPresent(RestTimer.self, forKey: .restTimer)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        excludedFromCalibration = try c.decodeIfPresent(Bool.self, forKey: .excludedFromCalibration) ?? false
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    /// Starts a recording session.
    public static func start(
        on device: SourceDevice,
        context: RoutineContext? = nil,
        learningState: LearningState = .calibration,
        now: Date = .now,
        uptime: Double? = nil
    ) -> WorkoutSession {
        WorkoutSession(sourceDevice: device, startedAt: now, startUptime: uptime, context: context, learningState: learningState)
    }

    // MARK: Derived

    public var isRoutineWorkout: Bool { routineId != nil }
    public var title: String { dayName ?? "Free workout" }
    public var allSets: [WorkoutSet] { exercises.flatMap(\.sets) }
    public var workingSetCount: Int { allSets.filter(\.isWorkingSet).count }
    public var performedExerciseIds: Set<String> {
        Set(exercises.filter { !$0.sets.isEmpty }.map(\.performedExerciseId))
    }

    /// Wall time minus pauses, up to `now` (or the end).
    public func activeDuration(at now: Date) -> TimeInterval {
        let end = endedAt ?? now
        let paused = pauses.reduce(0.0) { total, pause in
            total + max(0, (pause.endedAt ?? end).timeIntervalSince(pause.startedAt))
        }
        return max(0, end.timeIntervalSince(startedAt) - paused)
    }

    /// Monotonic offset in ms from the session start, when both clocks are known.
    public func offsetMs(uptime: Double?) -> Int? {
        guard let uptime, let startUptime else { return nil }
        return Int(((uptime - startUptime) * 1000).rounded())
    }

    public func exercise(_ id: UUID) -> WorkoutExercise? { exercises.first { $0.id == id } }

    /// Planned slots of the routine day that have no performed sets yet, in order.
    public func remainingSlots(in day: RoutineDay?) -> [RoutineSlot] {
        guard let day else { return [] }
        let doneSlots = Set(exercises.filter { !$0.sets.isEmpty }.compactMap(\.slotId))
        return day.slots.filter { !doneSlots.contains($0.id) }
    }

    // MARK: Lifecycle

    public mutating func pause(now: Date = .now) throws {
        try transition(to: .paused)
        pauses.append(WorkoutPause(startedAt: now))
        restTimer?.pause(at: now)
        touch(now)
    }

    public mutating func resume(now: Date = .now) throws {
        try transition(to: .recording)
        if let last = pauses.indices.last, pauses[last].endedAt == nil { pauses[last].endedAt = now }
        restTimer?.resume(at: now)
        touch(now)
    }

    /// Ends the workout. A started-but-unlogged set is discarded; logged data is kept.
    public mutating func finish(now: Date = .now) throws {
        try transition(to: .ending)
        if let last = pauses.indices.last, pauses[last].endedAt == nil { pauses[last].endedAt = now }
        activeSet = nil
        restTimer = nil
        endedAt = now
        try transition(to: .ended)
        touch(now)
    }

    /// `updatedAt` only moves forward, even if this device's clock is behind the one that
    /// last wrote the session (sync conflict resolution is last-writer-wins by `updatedAt`).
    private mutating func touch(_ now: Date) {
        updatedAt = max(now, updatedAt.addingTimeInterval(0.001))
    }

    private mutating func transition(to next: WorkoutLifecycleState) throws {
        guard state.canTransition(to: next) else { throw WorkoutError.invalidTransition(from: state, to: next) }
        state = next
    }

    /// Sets can be edited while active and after the workout ended (history corrections).
    private func requireEditable() throws {
        guard state != .idle && state != .ending else { throw WorkoutError.notEditable }
    }

    // MARK: Exercises

    /// Adds an exercise, or returns the existing one for the same slot and performed exercise.
    @discardableResult
    public mutating func addExercise(
        performedExerciseId: String,
        slot: RoutineSlot? = nil,
        now: Date = .now
    ) throws -> UUID {
        try requireEditable()
        if let slot, let existing = exercises.first(where: { $0.slotId == slot.id && $0.performedExerciseId == performedExerciseId }) {
            return existing.id
        }
        let provenance: ExerciseProvenance = slot == nil ? .added : (slot?.exerciseId == performedExerciseId ? .planned : .substituted)
        let exercise = WorkoutExercise(
            orderIndex: exercises.count,
            plannedExerciseId: slot?.exerciseId,
            performedExerciseId: performedExerciseId,
            slotId: slot?.id,
            provenance: provenance,
            supersetGroupId: slot?.supersetGroupId
        )
        exercises.append(exercise)
        touch(now)
        return exercise.id
    }

    public mutating func removeExercise(_ id: UUID, now: Date = .now) throws {
        try requireEditable()
        guard exercises.contains(where: { $0.id == id }) else { throw WorkoutError.unknownExercise(id) }
        exercises.removeAll { $0.id == id }
        for index in exercises.indices { exercises[index].orderIndex = index }
        if activeSet?.workoutExerciseId == id { activeSet = nil }
        touch(now)
    }

    // MARK: Sets

    /// Marks the start of a set, for pairing with sensor data.
    public mutating func beginSet(exercise id: UUID, now: Date = .now, uptime: Double? = nil) throws {
        guard state == .recording else { throw WorkoutError.notEditable }
        guard exercise(id) != nil else { throw WorkoutError.unknownExercise(id) }
        guard activeSet == nil else { throw WorkoutError.setInProgress }
        activeSet = ActiveSet(workoutExerciseId: id, startedAt: now, startOffsetMs: offsetMs(uptime: uptime))
        restTimer = nil
        touch(now)
    }

    public mutating func cancelActiveSet(now: Date = .now) {
        guard activeSet != nil else { return }
        activeSet = nil
        touch(now)
    }

    /// Logs a set. Uses the started set's time window when it belongs to this exercise,
    /// and starts the rest timer when `restSeconds` > 0.
    @discardableResult
    public mutating func logSet(
        exercise id: UUID,
        entry: SetEntry,
        restSeconds: Int? = nil,
        now: Date = .now,
        uptime: Double? = nil
    ) throws -> UUID {
        try requireEditable()
        guard let index = exercises.firstIndex(where: { $0.id == id }) else { throw WorkoutError.unknownExercise(id) }
        let issues = entry.validate()
        guard issues.isEmpty else { throw WorkoutError.invalidEntry(issues) }
        let started = activeSet?.workoutExerciseId == id ? activeSet : nil
        let set = WorkoutSet(
            setIndex: exercises[index].sets.count,
            startedAt: started?.startedAt,
            endedAt: now,
            startOffsetMs: started?.startOffsetMs,
            endOffsetMs: offsetMs(uptime: uptime),
            entry: entry.confirmed()
        )
        exercises[index].sets.append(set)
        if started != nil { activeSet = nil }
        if state == .recording, let restSeconds, restSeconds > 0 {
            restTimer = RestTimer(durationSeconds: restSeconds, startedAt: now, afterSetId: set.id)
        }
        touch(now)
        return set.id
    }

    public mutating func updateSet(_ setId: UUID, entry: SetEntry, now: Date = .now) throws {
        try requireEditable()
        let issues = entry.validate()
        guard issues.isEmpty else { throw WorkoutError.invalidEntry(issues) }
        let (e, s) = try locate(setId)
        exercises[e].sets[s].entry = entry.confirmed()
        touch(now)
    }

    public mutating func deleteSet(_ setId: UUID, now: Date = .now) throws {
        try requireEditable()
        let (e, s) = try locate(setId)
        exercises[e].sets.remove(at: s)
        for index in exercises[e].sets.indices { exercises[e].sets[index].setIndex = index }
        if restTimer?.afterSetId == setId { restTimer = nil }
        touch(now)
    }

    /// Links sensor chunks to a set (Watch, after the chunks are written).
    public mutating func attachSensorChunks(_ chunkIds: [UUID], to setId: UUID, now: Date = .now) throws {
        let (e, s) = try locate(setId)
        var ids = exercises[e].sets[s].sensorChunkIds
        for id in chunkIds where !ids.contains(id) { ids.append(id) }
        exercises[e].sets[s].sensorChunkIds = ids
        touch(now)
    }

    /// Links each sensor chunk to every timed set whose window it overlaps. Chunks are given as
    /// monotonic (device uptime) ranges. Idempotent: call on chunk arrival and after logging a set,
    /// because a chunk can be sealed before or after the set it belongs to is logged.
    public mutating func linkSensorChunks(_ chunks: [SensorWindow], now: Date = .now) {
        guard let startUptime, !chunks.isEmpty else { return }
        var changed = false
        for e in exercises.indices {
            for s in exercises[e].sets.indices {
                let set = exercises[e].sets[s]
                guard let startMs = set.startOffsetMs, let endMs = set.endOffsetMs else { continue }
                let start = startUptime + Double(startMs) / 1000
                let end = startUptime + Double(endMs) / 1000
                for chunk in chunks where chunk.start <= end && chunk.end >= start && !set.sensorChunkIds.contains(chunk.id) {
                    exercises[e].sets[s].sensorChunkIds.append(chunk.id)
                    changed = true
                }
            }
        }
        if changed { touch(now) }
    }

    private func locate(_ setId: UUID) throws -> (Int, Int) {
        for (e, exercise) in exercises.enumerated() {
            if let s = exercise.sets.firstIndex(where: { $0.id == setId }) { return (e, s) }
        }
        throw WorkoutError.unknownSet(setId)
    }

    // MARK: Review (PRD §3.2 step 4, M5)

    public mutating func setLabelStatus(_ status: LabelStatus, for setId: UUID, now: Date = .now) throws {
        let (e, s) = try locate(setId)
        exercises[e].sets[s].labelStatus = status
        touch(now)
    }

    /// Corrects which exercise was actually performed. The plan is kept as it was.
    public mutating func changePerformedExercise(_ id: UUID, to exerciseId: String, now: Date = .now) throws {
        guard let index = exercises.firstIndex(where: { $0.id == id }) else { throw WorkoutError.unknownExercise(id) }
        exercises[index].performedExerciseId = exerciseId
        if let planned = exercises[index].plannedExerciseId {
            exercises[index].provenance = planned == exerciseId ? .planned : .substituted
        }
        touch(now)
    }

    public mutating func setExcludedFromCalibration(_ excluded: Bool, now: Date = .now) {
        excludedFromCalibration = excluded
        touch(now)
    }

    // MARK: Rest

    public mutating func skipRest(now: Date = .now) {
        restTimer = nil
        touch(now)
    }

    public mutating func updateRest(now: Date = .now, _ change: (inout RestTimer) -> Void) {
        guard var timer = restTimer else { return }
        change(&timer)
        restTimer = timer
        touch(now)
    }
}

/// Prefill for the next set (PRD §13.3): this session's previous set, then the last
/// logged set from history, then the routine plan. Weight is never inferred.
public enum SetPrefill {
    public static func suggest(
        previousInSession: SetEntry?,
        lastUsed: SetEntry?,
        slot: RoutineSlot?,
        exercise: Exercise?
    ) -> SetEntry {
        let laterality = slot?.laterality ?? exercise?.laterality ?? .bilateral
        let meaning = slot?.repCountMeaning ?? RepCountMeaning.default(for: laterality)
        let side = SetSide.default(for: laterality)

        if let source = previousInSession ?? lastUsed {
            var entry = SetEntry(
                repCount: source.repCount,
                repCountSource: .lastUsed,
                repCountMeaning: meaning ?? source.repCountMeaning,
                durationSeconds: source.durationSeconds,
                load: source.load.map { SetLoad(value: $0.value, unit: $0.unit, semantics: $0.semantics, provenance: .lastUsed) },
                side: previousInSession?.side ?? side
            )
            // A planned load is a better hint than none.
            if entry.load == nil, let target = slot?.targetLoad { entry.load = SetLoad(target: target) }
            return entry
        }

        let reps = slot?.repRange?.min ?? (exercise?.trackingMode == .repetition ? 10 : nil)
        let duration = slot?.targetDurationSeconds
        return SetEntry(
            repCount: duration == nil ? reps : nil,
            repCountSource: .planned,
            repCountMeaning: meaning,
            durationSeconds: duration,
            load: slot?.targetLoad.map(SetLoad.init(target:)),
            side: side
        )
    }
}
