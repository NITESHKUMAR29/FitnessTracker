import Foundation
import Testing
@testable import DomainModels

func slot(_ exerciseId: String, group: String? = nil) -> RoutineSlot {
    RoutineSlot(exerciseId: exerciseId, repRange: RepRange(min: 8, max: 12), supersetGroupId: group)
}

@Suite("Supersets")
struct SupersetTests {
    @Test func linkAndUnlink() {
        var day = RoutineDay(name: "Arms", slots: [slot("a"), slot("b"), slot("c"), slot("d")])
        day.linkWithPrevious(slotId: day.slots[1].id)
        day.linkWithPrevious(slotId: day.slots[2].id)
        let group = day.slots[0].supersetGroupId
        #expect(group != nil)
        #expect(day.slots[0...2].allSatisfy { $0.supersetGroupId == group })
        #expect(day.slots[3].supersetGroupId == nil)
        #expect(day.supersetLabels.values.allSatisfy { $0 == "A" })

        // Unlinking the middle slot leaves a single "a" (dropped) and a single "c" (dropped).
        day.unlink(slotId: day.slots[1].id)
        #expect(day.slots.allSatisfy { $0.supersetGroupId == nil })
    }

    @Test func unlinkingFirstOfThreeKeepsTheRestTogether() {
        var day = RoutineDay(name: "D", slots: [slot("a", group: "g"), slot("b", group: "g"), slot("c", group: "g")])
        day.unlink(slotId: day.slots[0].id)
        #expect(day.slots[0].supersetGroupId == nil)
        #expect(day.slots[1].supersetGroupId != nil && day.slots[1].supersetGroupId == day.slots[2].supersetGroupId)
    }

    @Test func linkingFirstSlotDoesNothing() {
        var day = RoutineDay(name: "D", slots: [slot("a"), slot("b")])
        day.linkWithPrevious(slotId: day.slots[0].id)
        #expect(day.slots.allSatisfy { $0.supersetGroupId == nil })
    }

    @Test func movingASlotOutSplitsTheGroup() {
        var day = RoutineDay(name: "D", slots: [slot("a", group: "g"), slot("b", group: "g"), slot("c"), slot("d", group: "g")])
        day.normalizeSupersets()
        #expect(day.slots[3].supersetGroupId == nil, "a lone member after a gap is dropped")
        #expect(day.slots[0].supersetGroupId == "g" && day.slots[1].supersetGroupId == "g")

        var three = RoutineDay(name: "D", slots: [slot("a", group: "g"), slot("b", group: "g"), slot("c"), slot("d", group: "g"), slot("e", group: "g")])
        three.normalizeSupersets()
        #expect(three.slots[0].supersetGroupId == "g")
        #expect(three.slots[3].supersetGroupId != nil && three.slots[3].supersetGroupId != "g", "second run becomes its own superset")
        #expect(three.supersetLabels[three.slots[3].id] == "B")
    }

    @Test func removingAMemberDissolvesAPair() {
        var day = RoutineDay(name: "D", slots: [slot("a", group: "g"), slot("b", group: "g"), slot("c")])
        day.removeSlots(atOffsets: [1])
        #expect(day.slots.map(\.exerciseId) == ["a", "c"])
        #expect(day.slots[0].supersetGroupId == nil)
    }

    @Test func validationCatchesBrokenSupersets() {
        let day = RoutineDay(name: "D", slots: [slot("a", group: "g"), slot("b"), slot("c", group: "g")])
        let routine = Routine(name: "R", days: [day])
        #expect(routine.validate() == [.brokenSuperset(dayId: day.id)])
    }
}

@Suite("Reordering")
struct ReorderTests {
    @Test(arguments: [
        (IndexSet([0]), 3, ["b", "c", "a", "d"]),
        (IndexSet([3]), 0, ["d", "a", "b", "c"]),
        (IndexSet([0, 2]), 4, ["b", "d", "a", "c"]),
        (IndexSet([1]), 1, ["a", "b", "c", "d"]),
    ])
    func moveMatchesSwiftUISemantics(source: IndexSet, destination: Int, expected: [String]) {
        var values = ["a", "b", "c", "d"]
        values.moveElements(fromOffsets: source, toOffset: destination)
        #expect(values == expected)
    }

    @Test func removingTheNextDayClearsThePointer() {
        let a = RoutineDay(name: "A"), b = RoutineDay(name: "B")
        var routine = Routine(name: "R", nextDayId: b.id, days: [a, b])
        routine.removeDays(atOffsets: [1])
        #expect(routine.nextDayId == nil)
        #expect(routine.plannedDay(on: Date())?.id == a.id)
    }
}

@Suite("Schedule")
struct ScheduleTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2026-12-21 is a Monday (weekday 2).
    func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    @Test func rotationFollowsPointerAndWraps() {
        let days = ["Push", "Pull", "Legs"].map { RoutineDay(name: $0) }
        var routine = Routine(name: "PPL", schedule: .rotation, days: days)
        #expect(routine.plannedDay(on: date(21))?.name == "Push")
        routine.advance(after: days[0].id)
        #expect(routine.plannedDay(on: date(21))?.name == "Pull")
        routine.advance(after: days[2].id)
        #expect(routine.plannedDay(on: date(21))?.name == "Push")
        #expect(routine.isTrainingDay(date(27)))
    }

    @Test func weeklyPicksTodayOrTheNextPinnedDay() {
        let routine = Routine(name: "Bro", schedule: .weekly, days: [
            RoutineDay(name: "Chest", weekday: 2), RoutineDay(name: "Back", weekday: 4), RoutineDay(name: "Legs", weekday: 6),
        ])
        #expect(routine.plannedDay(on: date(21), calendar: calendar)?.name == "Chest")   // Mon
        #expect(routine.plannedDay(on: date(22), calendar: calendar)?.name == "Back")    // Tue → Wed
        #expect(routine.plannedDay(on: date(26), calendar: calendar)?.name == "Chest")   // Sat → Mon
        #expect(routine.isTrainingDay(date(23), calendar: calendar))
        #expect(!routine.isTrainingDay(date(22), calendar: calendar))
    }

    @Test func emptyRoutineHasNoPlannedDay() {
        #expect(Routine(name: "Empty").plannedDay(on: Date()) == nil)
    }
}

@Suite("Routine validation")
struct RoutineValidationTests {
    @Test func validRoutinePasses() {
        let routine = Routine(name: "R", isActive: true, days: [RoutineDay(name: "A", slots: [slot("x")])])
        #expect(routine.validate().isEmpty)
    }

    @Test func reportsEveryProblem() {
        var bad = slot("x")
        bad.targetSets = 0
        bad.repRange = RepRange(min: 12, max: 8)
        bad.restSeconds = 9999
        bad.tempo = String(repeating: "1", count: 30)
        bad.alternatives = ["x", "y", "y"]
        bad.targetLoad = TargetLoad(value: -5, unit: .kg, semantics: .totalExternal)
        bad.targetDurationSeconds = 1
        let day = RoutineDay(name: " ", slots: [bad])
        let routine = Routine(name: "", days: [day])
        let issues = Set(routine.validate())
        #expect(issues == [
            .missingName, .missingDayName(dayId: day.id), .invalidSets(slotId: bad.id), .invalidRepRange(slotId: bad.id),
            .invalidRest(slotId: bad.id), .tempoTooLong(slotId: bad.id), .alternativeRepeatsExercise(slotId: bad.id),
            .invalidLoad(slotId: bad.id), .invalidDuration(slotId: bad.id),
        ])
    }

    @Test func activeNeedsADay() {
        #expect(Routine(name: "R", isActive: true).validate() == [.noDaysToActivate])
    }

    @Test func weeklyNeedsUniqueWeekdays() {
        let a = RoutineDay(name: "A", weekday: 2), b = RoutineDay(name: "B", weekday: 2), c = RoutineDay(name: "C")
        let routine = Routine(name: "R", schedule: .weekly, days: [a, b, c])
        #expect(Set(routine.validate()) == [.duplicateWeekday(dayId: b.id), .missingWeekday(dayId: c.id)])
    }
}

@Suite("Duplicate and context")
struct DuplicateAndContextTests {
    @Test func duplicateHasNewIdsAndSameContent() {
        let push = RoutineDay(name: "Push", slots: [slot("bench", group: "g"), slot("fly", group: "g"), slot("dip")])
        let pull = RoutineDay(name: "Pull", slots: [slot("row")])
        let original = Routine(name: "PPL", isActive: true, nextDayId: pull.id, days: [push, pull])
        let copy = original.duplicated()

        #expect(copy.id != original.id && copy.name == "PPL copy" && !copy.isActive)
        #expect(Set(copy.days.map(\.id)).isDisjoint(with: original.days.map(\.id)))
        let originalSlotIds = Set(original.days.flatMap { $0.slots.map(\.id) })
        #expect(copy.days.flatMap { $0.slots.map(\.id) }.allSatisfy { !originalSlotIds.contains($0) })
        #expect(copy.days.map { $0.slots.map(\.exerciseId) } == original.days.map { $0.slots.map(\.exerciseId) })
        #expect(copy.days[0].slots[0].supersetGroupId == copy.days[0].slots[1].supersetGroupId)
        #expect(copy.days[0].slots[0].supersetGroupId != "g")
        #expect(copy.nextDayId == copy.days[1].id, "pointer follows the copied day")
        #expect(copy.validate().isEmpty)
    }

    @Test func contextListsPlannedThenAlternativesAndFindsNextSlot() {
        var bench = slot("bench")
        bench.alternatives = ["db_bench", "machine_press"]
        var press = slot("ohp")
        press.alternatives = ["db_bench"]
        let day = RoutineDay(name: "Push", slots: [bench, press])
        let context = RoutineContext(routine: Routine(name: "R", days: [day]), day: day)

        #expect(context.candidateExerciseIds == ["bench", "ohp", "db_bench", "machine_press"])
        #expect(context.nextSlot(completedExerciseIds: [])?.id == bench.id)
        #expect(context.nextSlot(completedExerciseIds: ["machine_press"])?.id == press.id, "a substitute completes the slot")
        #expect(context.nextSlot(completedExerciseIds: ["bench", "ohp"]) == nil)
    }

    @Test func slotDefaultsFollowTheExercise() {
        let plank = Exercise(id: "plank", displayName: "Plank", source: .builtin, modality: .calisthenics, equipment: [.bodyweight],
                             movementPattern: [.coreAntiExtension], primaryMuscles: [.abs], laterality: .bilateral,
                             trackingMode: .hold, loadSemantics: .bodyweight, wristObservability: .low, defaultRestSeconds: 60)
        let holdSlot = RoutineSlot(exercise: plank, defaultRestSeconds: 90)
        #expect(holdSlot.repRange == nil && holdSlot.targetDurationSeconds == 30 && holdSlot.restSeconds == 60)

        var row = plank
        row.trackingMode = .repetition
        row.laterality = .unilateral
        row.defaultRestSeconds = nil
        let rowSlot = RoutineSlot(exercise: row, defaultRestSeconds: 90)
        #expect(rowSlot.repRange == RepRange(min: 8, max: 12) && rowSlot.restSeconds == 90)
        #expect(rowSlot.repCountMeaning == .perSide)
    }
}
