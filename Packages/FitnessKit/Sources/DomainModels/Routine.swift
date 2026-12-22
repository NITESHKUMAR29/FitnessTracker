import Foundation

// Routines, training days and exercise slots (PRD §6, §14.2).

public enum SplitType: String, ExerciseVocabulary {
    case pushPullLegs = "push_pull_legs"
    case upperLower = "upper_lower"
    case fullBody = "full_body"
    case broSplit = "bro_split"
    case custom

    public var displayName: String {
        switch self {
        case .pushPullLegs: "Push / Pull / Legs"
        case .upperLower: "Upper / Lower"
        case .fullBody: "Full body"
        case .broSplit: "Bro split"
        case .custom: "Custom"
        }
    }
}

/// How the next training day is chosen.
public enum RoutineSchedule: String, ExerciseVocabulary {
    /// Days repeat in order, whatever the weekday (A → B → C → A…).
    case rotation
    /// Each day is pinned to a weekday.
    case weekly

    public var displayName: String {
        switch self {
        case .rotation: "Rotation (in order)"
        case .weekly: "Fixed weekdays"
        }
    }
}

/// Where rest goes inside a superset (PRD §12.3: store the choice explicitly).
public enum SupersetRestPolicy: String, ExerciseVocabulary {
    case afterEachExercise = "after_each_exercise"
    case afterRound = "after_round"

    public var displayName: String {
        switch self {
        case .afterEachExercise: "After each exercise"
        case .afterRound: "After the full round"
        }
    }
}

/// What a rep count means for one-side work (PRD §12.4). Never converted silently.
public enum RepCountMeaning: String, ExerciseVocabulary {
    case perSide = "per_side"
    case totalRepetitions = "total_repetitions"
    case pairedRepetition = "paired_repetition"

    public var displayName: String {
        switch self {
        case .perSide: "Reps per side"
        case .totalRepetitions: "Total reps (both sides)"
        case .pairedRepetition: "Pairs (left + right = 1)"
        }
    }

    /// Sensible default for a laterality; nil when the question doesn't apply.
    public static func `default`(for laterality: Laterality) -> RepCountMeaning? {
        switch laterality {
        case .unilateral: .perSide
        case .alternating: .totalRepetitions
        case .bilateral, .bilateralOrUnilateral, .notApplicable: nil
        }
    }
}

public struct RepRange: Codable, Sendable, Hashable {
    public var min: Int
    public var max: Int

    public init(min: Int, max: Int) {
        self.min = min
        self.max = max
    }

    public static let validReps = 1...100

    public var isValid: Bool { Self.validReps.contains(min) && Self.validReps.contains(max) && min <= max }

    public var displayText: String { min == max ? "\(min)" : "\(min)–\(max)" }
}

/// A planned load. Always shown as "Planned", never as performed (PRD §13.3).
public struct TargetLoad: Codable, Sendable, Hashable {
    public var value: Double
    public var unit: WeightUnit
    public var semantics: LoadSemantics

    public init(value: Double, unit: WeightUnit, semantics: LoadSemantics) {
        self.value = value
        self.unit = unit
        self.semantics = semantics
    }

    public static let validValues = 0.0...1000.0

    public var displayText: String {
        "\(value.formatted(.number.precision(.fractionLength(0...2)))) \(unit.displayName)"
    }
}

public struct RoutineSlot: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var exerciseId: String
    /// Allowed substitutes, in preference order. Never contains `exerciseId`.
    public var alternatives: [String]
    public var targetSets: Int
    /// For repetition exercises.
    public var repRange: RepRange?
    /// For holds, timed and cardio work.
    public var targetDurationSeconds: Int?
    public var targetLoad: TargetLoad?
    public var restSeconds: Int?
    /// Free text such as "3-1-1".
    public var tempo: String?
    public var laterality: Laterality
    public var repCountMeaning: RepCountMeaning?
    /// Consecutive slots sharing an ID form one superset.
    public var supersetGroupId: String?
    public var notes: String?

    public static let validSets = 1...20
    public static let validDuration = 5...14_400
    public static let maxTempoLength = 20

    public init(
        id: String = RoutineID.newSlot(),
        exerciseId: String,
        alternatives: [String] = [],
        targetSets: Int = 3,
        repRange: RepRange? = nil,
        targetDurationSeconds: Int? = nil,
        targetLoad: TargetLoad? = nil,
        restSeconds: Int? = nil,
        tempo: String? = nil,
        laterality: Laterality = .bilateral,
        repCountMeaning: RepCountMeaning? = nil,
        supersetGroupId: String? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.exerciseId = exerciseId
        self.alternatives = alternatives
        self.targetSets = targetSets
        self.repRange = repRange
        self.targetDurationSeconds = targetDurationSeconds
        self.targetLoad = targetLoad
        self.restSeconds = restSeconds
        self.tempo = tempo
        self.laterality = laterality
        self.repCountMeaning = repCountMeaning
        self.supersetGroupId = supersetGroupId
        self.notes = notes
    }

    /// A slot prefilled from the exercise's own defaults.
    /// Target load stays empty until the user plans one.
    public init(exercise: Exercise, defaultRestSeconds: Int) {
        let usesReps = exercise.trackingMode == .repetition
        let timed = exercise.trackingMode == .hold || exercise.trackingMode == .duration || exercise.trackingMode == .interval
        self.init(
            exerciseId: exercise.id,
            targetSets: exercise.modality == .cardio ? 1 : 3,
            repRange: usesReps ? RepRange(min: 8, max: 12) : nil,
            targetDurationSeconds: timed ? (exercise.trackingMode == .hold ? 30 : 600) : nil,
            restSeconds: exercise.defaultRestSeconds ?? (exercise.modality == .cardio ? nil : defaultRestSeconds),
            laterality: exercise.laterality,
            repCountMeaning: RepCountMeaning.default(for: exercise.laterality)
        )
    }

    /// Exercises the user may perform in this slot: planned first, then alternatives.
    public var candidateExerciseIds: [String] { [exerciseId] + alternatives }
}

public struct RoutineDay: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// 1 = Sunday … 7 = Saturday (Calendar.weekday). Used by weekly schedules.
    public var weekday: Int?
    public var supersetRest: SupersetRestPolicy
    public var notes: String?
    public var slots: [RoutineSlot]

    public init(
        id: String = RoutineID.newDay(),
        name: String,
        weekday: Int? = nil,
        supersetRest: SupersetRestPolicy = .afterRound,
        notes: String? = nil,
        slots: [RoutineSlot] = []
    ) {
        self.id = id
        self.name = name
        self.weekday = weekday
        self.supersetRest = supersetRest
        self.notes = notes
        self.slots = slots
    }

    public static let validWeekdays = 1...7

    /// Superset label ("A", "B"…) per slot, for display. Slots outside a superset have none.
    public var supersetLabels: [String: String] {
        var labels: [String: String] = [:]
        var groupLetters: [String: String] = [:]
        for slot in slots {
            guard let group = slot.supersetGroupId else { continue }
            if groupLetters[group] == nil {
                let index = groupLetters.count
                groupLetters[group] = String(UnicodeScalar(UInt8(65 + index % 26)))
            }
            labels[slot.id] = groupLetters[group]
        }
        return labels
    }

    // MARK: Editing

    public mutating func moveSlots(fromOffsets source: IndexSet, toOffset destination: Int) {
        slots.moveElements(fromOffsets: source, toOffset: destination)
        normalizeSupersets()
    }

    public mutating func removeSlots(atOffsets offsets: IndexSet) {
        slots.removeElements(atOffsets: offsets)
        normalizeSupersets()
    }

    /// Joins the slot to the superset of the slot above it (creating one if needed).
    public mutating func linkWithPrevious(slotId: String) {
        guard let index = slots.firstIndex(where: { $0.id == slotId }), index > 0 else { return }
        let group = slots[index - 1].supersetGroupId ?? RoutineID.newSuperset()
        slots[index - 1].supersetGroupId = group
        slots[index].supersetGroupId = group
        normalizeSupersets()
    }

    /// Takes the slot out of its superset. Slots after it in the same group form their own group.
    public mutating func unlink(slotId: String) {
        guard let index = slots.firstIndex(where: { $0.id == slotId }), let group = slots[index].supersetGroupId else { return }
        slots[index].supersetGroupId = nil
        let newGroup = RoutineID.newSuperset()
        var next = index + 1
        while next < slots.count, slots[next].supersetGroupId == group {
            slots[next].supersetGroupId = newGroup
            next += 1
        }
        normalizeSupersets()
    }

    /// Keeps supersets contiguous and at least two slots long after any edit.
    public mutating func normalizeSupersets() {
        var seen: Set<String> = []
        for run in Self.supersetRuns(slots) {
            // A group split apart by a move: later runs get a fresh ID.
            let group = seen.contains(run.group) ? RoutineID.newSuperset() : run.group
            seen.insert(group)
            for index in run.range {
                slots[index].supersetGroupId = run.range.count < 2 ? nil : group
            }
        }
    }

    /// Maximal runs of consecutive slots sharing the same superset ID.
    static func supersetRuns(_ slots: [RoutineSlot]) -> [(group: String, range: Range<Int>)] {
        var runs: [(group: String, range: Range<Int>)] = []
        var start = 0
        while start < slots.count {
            guard let group = slots[start].supersetGroupId else { start += 1; continue }
            var end = start + 1
            while end < slots.count, slots[end].supersetGroupId == group { end += 1 }
            runs.append((group, start..<end))
            start = end
        }
        return runs
    }
}

public struct Routine: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var splitType: SplitType
    public var schedule: RoutineSchedule
    public var isActive: Bool
    public var isArchived: Bool
    /// Rotation pointer: the day to do next. Nil means the first day.
    public var nextDayId: String?
    public var days: [RoutineDay]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = RoutineID.newRoutine(),
        name: String,
        splitType: SplitType = .custom,
        schedule: RoutineSchedule = .rotation,
        isActive: Bool = false,
        isArchived: Bool = false,
        nextDayId: String? = nil,
        days: [RoutineDay] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.splitType = splitType
        self.schedule = schedule
        self.isActive = isActive
        self.isArchived = isArchived
        self.nextDayId = nextDayId
        self.days = days
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var exerciseCount: Int { days.reduce(0) { $0 + $1.slots.count } }

    /// Every exercise ID used, including alternatives.
    public var allExerciseIds: Set<String> {
        Set(days.flatMap { $0.slots.flatMap(\.candidateExerciseIds) })
    }

    /// Deep copy with new IDs, inactive and unarchived (PRD §6.1 duplicate).
    public func duplicated(name: String? = nil, now: Date = Date()) -> Routine {
        var copy = self
        copy.id = RoutineID.newRoutine()
        copy.name = name ?? "\(self.name) copy"
        copy.isActive = false
        copy.isArchived = false
        copy.createdAt = now
        copy.updatedAt = now
        var dayIds: [String: String] = [:]
        copy.days = days.map { day in
            var newDay = day
            newDay.id = RoutineID.newDay()
            dayIds[day.id] = newDay.id
            var groups: [String: String] = [:]
            newDay.slots = day.slots.map { slot in
                var newSlot = slot
                newSlot.id = RoutineID.newSlot()
                newSlot.supersetGroupId = slot.supersetGroupId.map { old in
                    if let existing = groups[old] { return existing }
                    let fresh = RoutineID.newSuperset()
                    groups[old] = fresh
                    return fresh
                }
                return newSlot
            }
            return newDay
        }
        copy.nextDayId = nextDayId.flatMap { dayIds[$0] }
        return copy
    }

    // MARK: Schedule

    /// The day planned for `date`. Rotation: the pointer (or the first day).
    /// Weekly: the day pinned to that weekday, else the next pinned day after it.
    public func plannedDay(on date: Date, calendar: Calendar = .current) -> RoutineDay? {
        guard !days.isEmpty else { return nil }
        switch schedule {
        case .rotation:
            return days.first { $0.id == nextDayId } ?? days.first
        case .weekly:
            let today = calendar.component(.weekday, from: date)
            let pinned = days.filter { $0.weekday != nil }
            guard !pinned.isEmpty else { return days.first }
            return pinned.min { lhs, rhs in
                Self.daysUntil(lhs.weekday!, from: today) < Self.daysUntil(rhs.weekday!, from: today)
            }
        }
    }

    /// Whether `plannedDay(on:)` is a training day on that date (weekly) — rotation is always "today".
    public func isTrainingDay(_ date: Date, calendar: Calendar = .current) -> Bool {
        switch schedule {
        case .rotation: !days.isEmpty
        case .weekly: days.contains { $0.weekday == calendar.component(.weekday, from: date) }
        }
    }

    /// Rotation: moves the pointer to the day after `completedDayId`, wrapping around.
    public mutating func advance(after completedDayId: String) {
        guard let index = days.firstIndex(where: { $0.id == completedDayId }) else { return }
        nextDayId = days[(index + 1) % days.count].id
    }

    static func daysUntil(_ weekday: Int, from today: Int) -> Int {
        (weekday - today + 7) % 7
    }

    // MARK: Editing

    public mutating func moveDays(fromOffsets source: IndexSet, toOffset destination: Int) {
        days.moveElements(fromOffsets: source, toOffset: destination)
    }

    public mutating func removeDays(atOffsets offsets: IndexSet) {
        let removed = offsets.map { days[$0].id }
        days.removeElements(atOffsets: offsets)
        if let next = nextDayId, removed.contains(next) { nextDayId = nil }
    }

    // MARK: Validation

    public enum Issue: Error, Sendable, Hashable {
        case missingName
        case missingDayName(dayId: String)
        case invalidWeekday(dayId: String)
        case missingWeekday(dayId: String)
        case duplicateWeekday(dayId: String)
        case invalidSets(slotId: String)
        case invalidRepRange(slotId: String)
        case invalidDuration(slotId: String)
        case invalidLoad(slotId: String)
        case invalidRest(slotId: String)
        case tempoTooLong(slotId: String)
        case alternativeRepeatsExercise(slotId: String)
        case brokenSuperset(dayId: String)
        case unknownExercise(slotId: String, exerciseId: String)
        case noDaysToActivate

        public var message: String {
            switch self {
            case .missingName: "Give the routine a name."
            case .missingDayName: "Every day needs a name."
            case .invalidWeekday: "Pick a weekday from Sunday to Saturday."
            case .missingWeekday: "With fixed weekdays, every day needs a weekday."
            case .duplicateWeekday: "Two days are on the same weekday."
            case .invalidSets: "Sets must be between \(RoutineSlot.validSets.lowerBound) and \(RoutineSlot.validSets.upperBound)."
            case .invalidRepRange: "Rep range must be 1–100, with the low end not above the high end."
            case .invalidDuration: "Duration must be between 5 seconds and 4 hours."
            case .invalidLoad: "Planned weight must be between 0 and 1000."
            case .invalidRest: "Rest must be between \(RestDuration.range.lowerBound) and \(RestDuration.range.upperBound) seconds."
            case .tempoTooLong: "Tempo is limited to \(RoutineSlot.maxTempoLength) characters."
            case .alternativeRepeatsExercise: "An alternative can't be the planned exercise itself, or listed twice."
            case .brokenSuperset: "Exercises in a superset must be next to each other."
            case .unknownExercise: "An exercise in this routine no longer exists."
            case .noDaysToActivate: "Add at least one day before making this routine active."
            }
        }
    }

    /// Checks that don't need the database. Exercise existence is checked by the repository.
    public func validate() -> [Issue] {
        var issues: [Issue] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.missingName) }
        if isActive && days.isEmpty { issues.append(.noDaysToActivate) }

        var usedWeekdays: Set<Int> = []
        for day in days {
            if day.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.missingDayName(dayId: day.id)) }
            if let weekday = day.weekday {
                if !RoutineDay.validWeekdays.contains(weekday) {
                    issues.append(.invalidWeekday(dayId: day.id))
                } else if schedule == .weekly, !usedWeekdays.insert(weekday).inserted {
                    issues.append(.duplicateWeekday(dayId: day.id))
                }
            } else if schedule == .weekly {
                issues.append(.missingWeekday(dayId: day.id))
            }

            let runs = RoutineDay.supersetRuns(day.slots)
            if Set(runs.map(\.group)).count != runs.count || runs.contains(where: { $0.range.count < 2 }) {
                issues.append(.brokenSuperset(dayId: day.id))
            }
            for slot in day.slots { issues += Self.validate(slot) }
        }
        var unique: [Issue] = []
        for issue in issues where !unique.contains(issue) { unique.append(issue) }
        return unique
    }

    static func validate(_ slot: RoutineSlot) -> [Issue] {
        var issues: [Issue] = []
        if !RoutineSlot.validSets.contains(slot.targetSets) { issues.append(.invalidSets(slotId: slot.id)) }
        if let range = slot.repRange, !range.isValid { issues.append(.invalidRepRange(slotId: slot.id)) }
        if let duration = slot.targetDurationSeconds, !RoutineSlot.validDuration.contains(duration) {
            issues.append(.invalidDuration(slotId: slot.id))
        }
        if let load = slot.targetLoad, !TargetLoad.validValues.contains(load.value) || load.value.isNaN {
            issues.append(.invalidLoad(slotId: slot.id))
        }
        if let rest = slot.restSeconds, !RestDuration.range.contains(rest) { issues.append(.invalidRest(slotId: slot.id)) }
        if let tempo = slot.tempo, tempo.count > RoutineSlot.maxTempoLength { issues.append(.tempoTooLong(slotId: slot.id)) }
        if slot.alternatives.contains(slot.exerciseId) || Set(slot.alternatives).count != slot.alternatives.count {
            issues.append(.alternativeRepeatsExercise(slotId: slot.id))
        }
        return issues
    }
}

/// Context the workout logger (M3) and later the recognizer use as a bounded prior (PRD §6.3, §6.4).
/// It is a hint about what is likely, never a label.
public struct RoutineContext: Sendable, Hashable {
    public var routineId: String
    public var routineName: String
    public var day: RoutineDay
    /// Planned exercises in slot order, then their alternatives; no repeats.
    public var candidateExerciseIds: [String]

    public init(routine: Routine, day: RoutineDay) {
        self.init(routineId: routine.id, routineName: routine.name, day: day)
    }

    /// For devices that only receive the planned day, e.g. the Watch after sync.
    public init(routineId: String, routineName: String, day: RoutineDay) {
        self.routineId = routineId
        self.routineName = routineName
        self.day = day
        var seen: Set<String> = []
        let planned = day.slots.map(\.exerciseId)
        let alternatives = day.slots.flatMap(\.alternatives)
        candidateExerciseIds = (planned + alternatives).filter { seen.insert($0).inserted }
    }

    /// The first slot whose planned exercise or alternatives are not in `done`.
    public func nextSlot(completedExerciseIds done: Set<String>) -> RoutineSlot? {
        day.slots.first { slot in done.isDisjoint(with: slot.candidateExerciseIds) }
    }
}

public enum RoutineID {
    public static func newRoutine() -> String { "routine_" + UUID().uuidString.lowercased() }
    public static func newDay() -> String { "day_" + UUID().uuidString.lowercased() }
    public static func newSlot() -> String { "slot_" + UUID().uuidString.lowercased() }
    public static func newSuperset() -> String { "ss_" + UUID().uuidString.lowercased() }
}

// SwiftUI-free versions of `move(fromOffsets:toOffset:)` / `remove(atOffsets:)` with the same semantics.
extension Array {
    public mutating func moveElements(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.filter { indices.contains($0) }
        let items = moving.map { self[$0] }
        let shift = moving.filter { $0 < destination }.count
        for index in moving.reversed() { remove(at: index) }
        insert(contentsOf: items, at: Swift.min(Swift.max(destination - shift, 0), count))
    }

    public mutating func removeElements(atOffsets offsets: IndexSet) {
        for index in offsets.reversed() where indices.contains(index) { remove(at: index) }
    }
}
