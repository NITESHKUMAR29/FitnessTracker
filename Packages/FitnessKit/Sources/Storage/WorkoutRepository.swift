import Foundation
import GRDB
import DomainModels

// MARK: - Records

extension SourceDevice: DatabaseValueConvertible {}
extension WorkoutLifecycleState: DatabaseValueConvertible {}
extension LearningState: DatabaseValueConvertible {}
extension MotionCaptureStatus: DatabaseValueConvertible {}
extension ExerciseProvenance: DatabaseValueConvertible {}
extension ValueProvenance: DatabaseValueConvertible {}
extension SetSide: DatabaseValueConvertible {}
extension SetCompletion: DatabaseValueConvertible {}
extension LabelStatus: DatabaseValueConvertible {}

/// UUIDs are stored as uppercase text so the database stays readable with sqlite3.
struct WorkoutSessionRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "workout_session"
    var id: String
    var schemaVersion: Int
    var sourceDevice: SourceDevice
    var startedAt: Date
    var endedAt: Date?
    var startUptime: Double?
    var state: WorkoutLifecycleState
    var routineId: String?
    var routineName: String?
    var dayId: String?
    var dayName: String?
    var learningState: LearningState
    var motionStatus: MotionCaptureStatus
    var pauses: [WorkoutPause]
    var activeSet: ActiveSet?
    var restTimer: RestTimer?
    var notes: String?
    var excludedFromCalibration: Bool
    var updatedAt: Date

    init(_ s: WorkoutSession) {
        id = s.id.uuidString
        schemaVersion = s.schemaVersion
        sourceDevice = s.sourceDevice
        startedAt = s.startedAt
        endedAt = s.endedAt
        startUptime = s.startUptime
        state = s.state
        routineId = s.routineId
        routineName = s.routineName
        dayId = s.dayId
        dayName = s.dayName
        learningState = s.learningState
        motionStatus = s.motionStatus
        pauses = s.pauses
        activeSet = s.activeSet
        restTimer = s.restTimer
        notes = s.notes
        excludedFromCalibration = s.excludedFromCalibration
        updatedAt = s.updatedAt
    }

    func session(exercises: [WorkoutExercise]) -> WorkoutSession {
        var s = WorkoutSession(
            id: UUID(uuidString: id) ?? UUID(),
            sourceDevice: sourceDevice,
            startedAt: startedAt,
            startUptime: startUptime,
            state: state,
            learningState: learningState,
            motionStatus: motionStatus
        )
        s.schemaVersion = schemaVersion
        s.endedAt = endedAt
        s.routineId = routineId
        s.routineName = routineName
        s.dayId = dayId
        s.dayName = dayName
        s.pauses = pauses
        s.activeSet = activeSet
        s.restTimer = restTimer
        s.notes = notes
        s.excludedFromCalibration = excludedFromCalibration
        s.exercises = exercises
        s.updatedAt = updatedAt
        return s
    }
}

struct WorkoutExerciseRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "workout_exercise"
    var id: String
    var sessionId: String
    var orderIndex: Int
    var plannedExerciseId: String?
    var performedExerciseId: String
    var slotId: String?
    var provenance: ExerciseProvenance
    var supersetGroupId: String?
    var notes: String?

    init(_ e: WorkoutExercise, sessionId: UUID) {
        id = e.id.uuidString
        self.sessionId = sessionId.uuidString
        orderIndex = e.orderIndex
        plannedExerciseId = e.plannedExerciseId
        performedExerciseId = e.performedExerciseId
        slotId = e.slotId
        provenance = e.provenance
        supersetGroupId = e.supersetGroupId
        notes = e.notes
    }

    func exercise(sets: [WorkoutSet]) -> WorkoutExercise {
        WorkoutExercise(
            id: UUID(uuidString: id) ?? UUID(),
            orderIndex: orderIndex,
            plannedExerciseId: plannedExerciseId,
            performedExerciseId: performedExerciseId,
            slotId: slotId,
            provenance: provenance,
            supersetGroupId: supersetGroupId,
            notes: notes,
            sets: sets
        )
    }
}

struct WorkoutSetRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "workout_set"
    var id: String
    var workoutExerciseId: String
    var setIndex: Int
    var startedAt: Date?
    var endedAt: Date
    var startOffsetMs: Int?
    var endOffsetMs: Int?
    var repCount: Int?
    var repCountSource: ValueProvenance?
    var repCountMeaning: RepCountMeaning?
    var durationSeconds: Int?
    var loadValue: Double?
    var loadUnit: WeightUnit?
    var loadSemantics: LoadSemantics?
    var loadProvenance: ValueProvenance?
    var side: SetSide
    var completion: SetCompletion
    var isWarmup: Bool
    var notes: String?
    var sensorChunkIds: [UUID]
    var labelStatus: LabelStatus

    init(_ s: WorkoutSet, exerciseId: UUID) {
        id = s.id.uuidString
        workoutExerciseId = exerciseId.uuidString
        setIndex = s.setIndex
        startedAt = s.startedAt
        endedAt = s.endedAt
        startOffsetMs = s.startOffsetMs
        endOffsetMs = s.endOffsetMs
        repCount = s.entry.repCount
        repCountSource = s.entry.repCountSource
        repCountMeaning = s.entry.repCountMeaning
        durationSeconds = s.entry.durationSeconds
        loadValue = s.entry.load?.value
        loadUnit = s.entry.load?.unit
        loadSemantics = s.entry.load?.semantics
        loadProvenance = s.entry.load?.provenance
        side = s.entry.side
        completion = s.entry.completion
        isWarmup = s.entry.isWarmup
        notes = s.entry.notes
        sensorChunkIds = s.sensorChunkIds
        labelStatus = s.labelStatus
    }

    var entry: SetEntry {
        var load: SetLoad?
        if let loadValue, let loadUnit, let loadSemantics {
            load = SetLoad(value: loadValue, unit: loadUnit, semantics: loadSemantics, provenance: loadProvenance ?? .userConfirmed)
        }
        return SetEntry(
            repCount: repCount,
            repCountSource: repCountSource,
            repCountMeaning: repCountMeaning,
            durationSeconds: durationSeconds,
            load: load,
            side: side,
            completion: completion,
            isWarmup: isWarmup,
            notes: notes
        )
    }

    var set: WorkoutSet {
        WorkoutSet(
            id: UUID(uuidString: id) ?? UUID(),
            setIndex: setIndex,
            startedAt: startedAt,
            endedAt: endedAt,
            startOffsetMs: startOffsetMs,
            endOffsetMs: endOffsetMs,
            entry: entry,
            sensorChunkIds: sensorChunkIds,
            labelStatus: labelStatus
        )
    }
}

public enum WorkoutStoreError: Error, Equatable, Sendable {
    /// FR-002: only one workout may be in progress.
    case anotherWorkoutActive(UUID)
    case notFound(UUID)
}

/// Last logged set of an exercise, for "Last used" prefill (PRD §13.3).
public struct LastLoggedSet: Sendable, Hashable {
    public var entry: SetEntry
    public var loggedAt: Date
    public var sessionId: UUID
}

// MARK: - Repository

/// Workout history on the iPhone. Sessions are saved as whole aggregates and are
/// idempotent by session id (last writer wins by `updatedAt`), ready for Watch sync (M4).
public struct WorkoutRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    // MARK: Reads

    public func session(id: UUID) async throws -> WorkoutSession? {
        try await database.reader.read { db in try Self.fetch(db, ids: [id.uuidString]).first }
    }

    public func observeSession(id: UUID) -> AsyncValueObservation<WorkoutSession?> {
        ValueObservation
            .tracking { db in try Self.fetch(db, ids: [id.uuidString]).first }
            .removeDuplicates()
            .values(in: database.reader)
    }

    /// The unfinished workout, if any (resume after the app was killed).
    /// `source` limits it to workouts recorded on one device.
    public func activeSession(source: SourceDevice? = nil) async throws -> WorkoutSession? {
        try await database.reader.read { db in try Self.active(db, source: source) }
    }

    public func observeActiveSession(source: SourceDevice? = nil) -> AsyncValueObservation<WorkoutSession?> {
        ValueObservation
            .tracking { db in try Self.active(db, source: source) }
            .removeDuplicates()
            .values(in: database.reader)
    }

    /// Finished workouts, newest first.
    public func observeHistory(limit: Int = 500) -> AsyncValueObservation<[WorkoutSession]> {
        ValueObservation
            .tracking { db in try Self.history(db, limit: limit) }
            .removeDuplicates()
            .values(in: database.reader)
    }

    public func history(limit: Int = 500) async throws -> [WorkoutSession] {
        try await database.reader.read { db in try Self.history(db, limit: limit) }
    }

    /// Most recent completed working set of an exercise in another workout.
    public func lastLoggedSet(exerciseId: String, excludingSession: UUID? = nil) async throws -> LastLoggedSet? {
        try await database.reader.read { db in
            let row = try Row.fetchOne(db, sql: """
                SELECT s.*, e.sessionId AS _sessionId FROM workout_set s
                JOIN workout_exercise e ON e.id = s.workoutExerciseId
                WHERE e.performedExerciseId = ? AND e.sessionId IS NOT ?
                  AND s.isWarmup = 0 AND s.completion IN ('completed', 'partial')
                ORDER BY s.endedAt DESC LIMIT 1
                """, arguments: [exerciseId, excludingSession?.uuidString])
            guard let row else { return nil }
            let record = try WorkoutSetRecord(row: row)
            let sessionId: String = row["_sessionId"]
            return LastLoggedSet(entry: record.entry, loggedAt: record.endedAt, sessionId: UUID(uuidString: sessionId) ?? UUID())
        }
    }

    // MARK: Writes

    /// Creates a new in-progress workout. Refuses when another one from the same device
    /// is still active (FR-002). A Watch workout that never synced its end cannot block the iPhone.
    public func start(_ session: WorkoutSession) async throws {
        try await database.writer.write { db in
            if let active = try Self.active(db, source: session.sourceDevice), active.id != session.id {
                throw WorkoutStoreError.anotherWorkoutActive(active.id)
            }
            try Self.save(db, session)
        }
    }

    /// Saves the whole session. Returns false when the stored copy is newer (stale write).
    @discardableResult
    public func save(_ session: WorkoutSession) async throws -> Bool {
        try await database.writer.write { db in try Self.save(db, session) }
    }

    /// Saves an ended workout and, the first time only, marks its exercises as used and
    /// advances the routine rotation — all in one transaction.
    public func complete(_ session: WorkoutSession, now: Date = Date()) async throws {
        try await database.writer.write { db in
            let wasEnded = try WorkoutSessionRecord.fetchOne(db, key: session.id.uuidString)?.state == .ended
            try Self.save(db, session)
            guard session.state == .ended, !wasEnded else { return }

            let finishedAt = session.endedAt ?? now
            for exercise in session.exercises where exercise.sets.contains(where: \.isWorkingSet) {
                // Unknown ids (e.g. from a newer catalogue on the Watch) must not block saving history.
                if try ExerciseRecord.exists(db, key: exercise.performedExerciseId) {
                    try ExerciseCatalogRepository.markUsed(db, exerciseId: exercise.performedExerciseId, at: finishedAt)
                }
            }
            if session.workingSetCount > 0, let routineId = session.routineId, let dayId = session.dayId,
               var routine = try RoutineRepository.fetch(db, ids: [routineId]).first,
               routine.days.contains(where: { $0.id == dayId }) {
                routine.advance(after: dayId)
                try RoutineRepository.save(db, routine, now: now)
            }
        }
    }

    public func delete(id: UUID) async throws {
        _ = try await database.writer.write { db in
            try WorkoutSessionRecord.deleteOne(db, key: id.uuidString)
        }
    }

    // MARK: Internals

    @discardableResult
    static func save(_ db: Database, _ session: WorkoutSession) throws -> Bool {
        if let stored = try WorkoutSessionRecord.fetchOne(db, key: session.id.uuidString),
           stored.updatedAt > session.updatedAt {
            return false
        }
        try WorkoutSessionRecord(session).upsert(db)
        // Children are replaced wholesale; cascades remove the old sets.
        try WorkoutExerciseRecord
            .filter(Column("sessionId") == session.id.uuidString)
            .deleteAll(db)
        for exercise in session.exercises {
            try WorkoutExerciseRecord(exercise, sessionId: session.id).insert(db)
            for set in exercise.sets {
                try WorkoutSetRecord(set, exerciseId: exercise.id).insert(db)
            }
        }
        return true
    }

    static func active(_ db: Database, source: SourceDevice? = nil) throws -> WorkoutSession? {
        let ids = try String.fetchAll(db, sql: """
            SELECT id FROM workout_session WHERE state IN ('recording', 'paused', 'ending')
              AND (? IS NULL OR sourceDevice = ?)
            ORDER BY startedAt DESC LIMIT 1
            """, arguments: [source?.rawValue, source?.rawValue])
        return try fetch(db, ids: ids).first
    }

    static func history(_ db: Database, limit: Int) throws -> [WorkoutSession] {
        let ids = try String.fetchAll(db, sql: """
            SELECT id FROM workout_session WHERE state = 'ended' ORDER BY startedAt DESC LIMIT ?
            """, arguments: [limit])
        return try fetch(db, ids: ids)
    }

    /// Sessions in the order of `ids`, with exercises and sets.
    static func fetch(_ db: Database, ids: [String]) throws -> [WorkoutSession] {
        guard !ids.isEmpty else { return [] }
        let sessions = try WorkoutSessionRecord.filter(keys: ids).fetchAll(db)
        let exercises = try WorkoutExerciseRecord
            .filter(ids.contains(Column("sessionId")))
            .order(Column("orderIndex"))
            .fetchAll(db)
        let sets = try WorkoutSetRecord
            .filter(exercises.map(\.id).contains(Column("workoutExerciseId")))
            .order(Column("setIndex"))
            .fetchAll(db)
        let setsByExercise = Dictionary(grouping: sets, by: \.workoutExerciseId)
        let exercisesBySession = Dictionary(grouping: exercises, by: \.sessionId)
        let byId = Dictionary(uniqueKeysWithValues: sessions.map { record in
            let children = (exercisesBySession[record.id] ?? []).map { e in
                e.exercise(sets: (setsByExercise[e.id] ?? []).map(\.set))
            }
            return (record.id, record.session(exercises: children))
        })
        return ids.compactMap { byId[$0] }
    }
}
