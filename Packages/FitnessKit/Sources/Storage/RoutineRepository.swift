import Foundation
import GRDB
import DomainModels
import Catalog

// MARK: - Records

struct RoutineRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "routine"
    var id: String
    var name: String
    var splitType: SplitType
    var schedule: RoutineSchedule
    var isActive: Bool
    var isArchived: Bool
    var nextDayId: String?
    var createdAt: Date
    var updatedAt: Date
}

struct RoutineDayRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "routine_day"
    var id: String
    var routineId: String
    var position: Int
    var name: String
    var weekday: Int?
    var supersetRest: SupersetRestPolicy
    var notes: String?
}

struct RoutineSlotRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "routine_slot"
    var id: String
    var dayId: String
    var position: Int
    var exerciseId: String
    var alternatives: [String]
    var targetSets: Int
    var repMin: Int?
    var repMax: Int?
    var targetDurationSeconds: Int?
    var targetLoadValue: Double?
    var targetLoadUnit: WeightUnit?
    var targetLoadSemantics: LoadSemantics?
    var restSeconds: Int?
    var tempo: String?
    var laterality: Laterality
    var repCountMeaning: RepCountMeaning?
    var supersetGroupId: String?
    var notes: String?

    init(_ slot: RoutineSlot, dayId: String, position: Int) {
        id = slot.id
        self.dayId = dayId
        self.position = position
        exerciseId = slot.exerciseId
        alternatives = slot.alternatives
        targetSets = slot.targetSets
        repMin = slot.repRange?.min
        repMax = slot.repRange?.max
        targetDurationSeconds = slot.targetDurationSeconds
        targetLoadValue = slot.targetLoad?.value
        targetLoadUnit = slot.targetLoad?.unit
        targetLoadSemantics = slot.targetLoad?.semantics
        restSeconds = slot.restSeconds
        tempo = slot.tempo
        laterality = slot.laterality
        repCountMeaning = slot.repCountMeaning
        supersetGroupId = slot.supersetGroupId
        notes = slot.notes
    }

    var slot: RoutineSlot {
        var load: TargetLoad?
        if let targetLoadValue, let targetLoadUnit, let targetLoadSemantics {
            load = TargetLoad(value: targetLoadValue, unit: targetLoadUnit, semantics: targetLoadSemantics)
        }
        var range: RepRange?
        if let repMin, let repMax { range = RepRange(min: repMin, max: repMax) }
        return RoutineSlot(
            id: id, exerciseId: exerciseId, alternatives: alternatives, targetSets: targetSets, repRange: range,
            targetDurationSeconds: targetDurationSeconds, targetLoad: load, restSeconds: restSeconds, tempo: tempo,
            laterality: laterality, repCountMeaning: repCountMeaning, supersetGroupId: supersetGroupId, notes: notes
        )
    }
}

extension SplitType: DatabaseValueConvertible {}
extension RoutineSchedule: DatabaseValueConvertible {}
extension SupersetRestPolicy: DatabaseValueConvertible {}
extension RepCountMeaning: DatabaseValueConvertible {}
extension WeightUnit: DatabaseValueConvertible {}

// MARK: - Repository

public enum RoutineError: Error, Equatable, Sendable {
    case invalid([Routine.Issue])
    case notFound(String)
    case archivedCannotBeActive
}

/// Routines, days, slots, alternatives and the routine context (PRD §16 RoutineRepository).
public struct RoutineRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    // MARK: Reading

    /// Active first, then by most recently edited. Includes archived ones.
    public func observeRoutines() -> AsyncValueObservation<[Routine]> {
        ValueObservation
            .tracking { db in try Self.fetchAll(db) }
            .removeDuplicates()
            .values(in: database.reader)
    }

    public func routines() async throws -> [Routine] {
        try await database.reader.read { db in try Self.fetchAll(db) }
    }

    public func routine(id: String) async throws -> Routine? {
        try await database.reader.read { db in try Self.fetch(db, ids: [id]).first }
    }

    public func observeRoutine(id: String) -> AsyncValueObservation<Routine?> {
        ValueObservation
            .tracking { db in try Self.fetch(db, ids: [id]).first }
            .removeDuplicates()
            .values(in: database.reader)
    }

    public func activeRoutine() async throws -> Routine? {
        try await database.reader.read { db in try Self.active(db) }
    }

    public func observeActiveRoutine() -> AsyncValueObservation<Routine?> {
        ValueObservation
            .tracking { db in try Self.active(db) }
            .removeDuplicates()
            .values(in: database.reader)
    }

    /// The planned day of the active routine, as a bounded prior for logging (PRD §6.4).
    /// Nil when no routine is active: a free workout is always allowed.
    public func activeContext(on date: Date = Date(), calendar: Calendar = .current) async throws -> RoutineContext? {
        guard let routine = try await activeRoutine(), let day = routine.plannedDay(on: date, calendar: calendar) else { return nil }
        return RoutineContext(routine: routine, day: day)
    }

    // MARK: Writing

    /// Validates and saves the whole routine. Making it active deactivates any other routine.
    @discardableResult
    public func save(_ routine: Routine, now: Date = Date()) async throws -> Routine {
        try await database.writer.write { db in try Self.save(db, routine, now: now) }
    }

    @discardableResult
    public func createBlank(name: String, splitType: SplitType = .custom, schedule: RoutineSchedule = .rotation, now: Date = Date()) async throws -> Routine {
        let routine = Routine(name: name, splitType: splitType, schedule: schedule, days: [RoutineDay(name: "Day 1", weekday: schedule == .weekly ? 2 : nil)], createdAt: now, updatedAt: now)
        return try await save(routine, now: now)
    }

    @discardableResult
    public func create(from template: RoutineTemplate, defaultRestSeconds: Int = RestDuration.default, now: Date = Date()) async throws -> Routine {
        try await database.writer.write { db in
            let exercises = try ExerciseCatalogRepository.items(db, ids: Array(template.exerciseIds))
            let byId = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0.exercise) })
            return try Self.save(db, template.makeRoutine(exercises: byId, defaultRestSeconds: defaultRestSeconds, now: now), now: now)
        }
    }

    @discardableResult
    public func duplicate(id: String, now: Date = Date()) async throws -> Routine {
        try await database.writer.write { db in
            guard let original = try Self.fetch(db, ids: [id]).first else { throw RoutineError.notFound(id) }
            return try Self.save(db, original.duplicated(now: now), now: now)
        }
    }

    /// Makes this routine the only active one, or clears the active routine when `id` is nil.
    public func setActive(id: String?, now: Date = Date()) async throws {
        try await database.writer.write { db in
            guard let id else {
                try RoutineRecord.filter(Column("isActive") == true).updateAll(db, Column("isActive").set(to: false))
                return
            }
            guard var routine = try Self.fetch(db, ids: [id]).first else { throw RoutineError.notFound(id) }
            guard !routine.isArchived else { throw RoutineError.archivedCannotBeActive }
            routine.isActive = true
            try Self.save(db, routine, now: now)
        }
    }

    /// Archiving also deactivates.
    public func setArchived(_ archived: Bool, id: String, now: Date = Date()) async throws {
        try await database.writer.write { db in
            guard var routine = try Self.fetch(db, ids: [id]).first else { throw RoutineError.notFound(id) }
            routine.isArchived = archived
            if archived { routine.isActive = false }
            try Self.save(db, routine, now: now)
        }
    }

    public func delete(id: String) async throws {
        try await database.writer.write { db in
            guard try RoutineRecord.deleteOne(db, key: id) else { throw RoutineError.notFound(id) }
        }
    }

    /// Rotation: choose which day comes next (skip or repeat a day).
    public func setNextDay(routineId: String, dayId: String, now: Date = Date()) async throws {
        try await database.writer.write { db in
            guard var routine = try Self.fetch(db, ids: [routineId]).first else { throw RoutineError.notFound(routineId) }
            guard routine.days.contains(where: { $0.id == dayId }) else { throw RoutineError.notFound(dayId) }
            routine.nextDayId = dayId
            try Self.save(db, routine, now: now)
        }
    }

    /// Rotation: called when a workout for `dayId` is finished (M3).
    public func advance(routineId: String, completedDayId: String, now: Date = Date()) async throws {
        try await database.writer.write { db in
            guard var routine = try Self.fetch(db, ids: [routineId]).first else { throw RoutineError.notFound(routineId) }
            routine.advance(after: completedDayId)
            try Self.save(db, routine, now: now)
        }
    }

    // MARK: - Database access

    @discardableResult
    static func save(_ db: Database, _ routine: Routine, now: Date) throws -> Routine {
        var routine = routine
        routine.name = routine.name.trimmingCharacters(in: .whitespacesAndNewlines)
        for index in routine.days.indices {
            routine.days[index].name = routine.days[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
            routine.days[index].normalizeSupersets()
        }
        if routine.isArchived { routine.isActive = false }
        if let next = routine.nextDayId, !routine.days.contains(where: { $0.id == next }) { routine.nextDayId = nil }

        var issues = routine.validate()
        let known = Set(try String.fetchAll(db, sql: "SELECT id FROM exercise"))
        for day in routine.days {
            for slot in day.slots {
                for id in slot.candidateExerciseIds where !known.contains(id) {
                    issues.append(.unknownExercise(slotId: slot.id, exerciseId: id))
                }
            }
        }
        guard issues.isEmpty else { throw RoutineError.invalid(issues) }

        let existing = try RoutineRecord.fetchOne(db, key: routine.id)
        routine.createdAt = existing?.createdAt ?? routine.createdAt
        routine.updatedAt = now

        if routine.isActive {
            try RoutineRecord
                .filter(Column("isActive") == true && Column("id") != routine.id)
                .updateAll(db, Column("isActive").set(to: false))
        }

        try RoutineRecord(
            id: routine.id, name: routine.name, splitType: routine.splitType, schedule: routine.schedule,
            isActive: routine.isActive, isArchived: routine.isArchived, nextDayId: routine.nextDayId,
            createdAt: routine.createdAt, updatedAt: routine.updatedAt
        ).upsert(db)

        // Days and slots are replaced as a whole. Workout sessions (M3) must reference
        // routine/day/slot IDs without foreign keys so this never deletes history.
        try RoutineDayRecord.filter(Column("routineId") == routine.id).deleteAll(db)
        for (dayIndex, day) in routine.days.enumerated() {
            try RoutineDayRecord(
                id: day.id, routineId: routine.id, position: dayIndex, name: day.name, weekday: day.weekday,
                supersetRest: day.supersetRest, notes: day.notes
            ).insert(db)
            for (slotIndex, slot) in day.slots.enumerated() {
                try RoutineSlotRecord(slot, dayId: day.id, position: slotIndex).insert(db)
            }
        }
        // Read back so callers get exactly what is stored (dates at SQLite precision).
        return try fetch(db, ids: [routine.id])[0]
    }

    static func active(_ db: Database) throws -> Routine? {
        guard let id = try String.fetchOne(db, sql: "SELECT id FROM routine WHERE isActive = 1") else { return nil }
        return try fetch(db, ids: [id]).first
    }

    static func fetchAll(_ db: Database) throws -> [Routine] {
        let ids = try String.fetchAll(db, sql: "SELECT id FROM routine ORDER BY isActive DESC, updatedAt DESC, name")
        return try fetch(db, ids: ids)
    }

    /// Loads routines with their days and slots, in the order of `ids`.
    static func fetch(_ db: Database, ids: [String]) throws -> [Routine] {
        guard !ids.isEmpty else { return [] }
        let routines = try RoutineRecord.fetchAll(db, keys: ids)
        let days = try RoutineDayRecord.filter(ids.contains(Column("routineId"))).order(Column("position")).fetchAll(db)
        let slots = try RoutineSlotRecord.filter(days.map(\.id).contains(Column("dayId"))).order(Column("position")).fetchAll(db)
        let slotsByDay = Dictionary(grouping: slots, by: \.dayId)
        let daysByRoutine = Dictionary(grouping: days, by: \.routineId)

        let byId = Dictionary(uniqueKeysWithValues: routines.map { record in
            let routineDays = (daysByRoutine[record.id] ?? []).map { day in
                RoutineDay(
                    id: day.id, name: day.name, weekday: day.weekday, supersetRest: day.supersetRest, notes: day.notes,
                    slots: (slotsByDay[day.id] ?? []).map(\.slot)
                )
            }
            return (record.id, Routine(
                id: record.id, name: record.name, splitType: record.splitType, schedule: record.schedule,
                isActive: record.isActive, isArchived: record.isArchived, nextDayId: record.nextDayId,
                days: routineDays, createdAt: record.createdAt, updatedAt: record.updatedAt
            ))
        })
        return ids.compactMap { byId[$0] }
    }
}
