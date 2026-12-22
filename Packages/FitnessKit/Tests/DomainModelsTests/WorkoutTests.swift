import Foundation
import Testing
@testable import DomainModels

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private func pushDay() -> (Routine, RoutineDay) {
    let bench = RoutineSlot(id: "slot_bench", exerciseId: "barbell_bench_press", alternatives: ["dumbbell_bench_press"],
                            repRange: RepRange(min: 6, max: 8), targetLoad: TargetLoad(value: 60, unit: .kg, semantics: .totalExternal),
                            restSeconds: 120)
    let fly = RoutineSlot(id: "slot_fly", exerciseId: "cable_fly", repRange: RepRange(min: 12, max: 15))
    let day = RoutineDay(id: "day_push", name: "Push", slots: [bench, fly])
    let routine = Routine(id: "routine_ppl", name: "PPL", splitType: .pushPullLegs, days: [day])
    return (routine, day)
}

@Suite("Workout session")
struct WorkoutSessionTests {
    @Test func startFromRoutineKeepsContext() {
        let (routine, day) = pushDay()
        let session = WorkoutSession.start(on: .watch, context: RoutineContext(routine: routine, day: day), now: t0, uptime: 500)
        #expect(session.state == .recording)
        #expect(session.routineId == "routine_ppl")
        #expect(session.dayId == "day_push")
        #expect(session.title == "Push")
        #expect(session.remainingSlots(in: day).map(\.id) == ["slot_bench", "slot_fly"])
    }

    @Test func plannedVersusPerformedExercise() throws {
        let (_, day) = pushDay()
        var session = WorkoutSession.start(on: .iphone, now: t0)
        let planned = try session.addExercise(performedExerciseId: "barbell_bench_press", slot: day.slots[0])
        let swapped = try session.addExercise(performedExerciseId: "dumbbell_bench_press", slot: day.slots[0])
        let free = try session.addExercise(performedExerciseId: "plank")
        #expect(session.exercise(planned)?.provenance == .planned)
        #expect(session.exercise(swapped)?.provenance == .substituted)
        #expect(session.exercise(swapped)?.plannedExerciseId == "barbell_bench_press")
        #expect(session.exercise(swapped)?.performedExerciseId == "dumbbell_bench_press")
        #expect(session.exercise(free)?.provenance == .added)
        #expect(session.exercise(free)?.plannedExerciseId == nil)
        // Adding the same slot + exercise again returns the existing one.
        #expect(try session.addExercise(performedExerciseId: "barbell_bench_press", slot: day.slots[0]) == planned)
    }

    @Test func timedSetGetsMonotonicWindowAndStartsRest() throws {
        var session = WorkoutSession.start(on: .watch, now: t0, uptime: 500)
        let ex = try session.addExercise(performedExerciseId: "barbell_bench_press")
        try session.beginSet(exercise: ex, now: at(60), uptime: 560)
        #expect(throws: WorkoutError.setInProgress) { try session.beginSet(exercise: ex, now: at(61), uptime: 561) }
        let load = SetLoad(value: 60, unit: .kg, semantics: .totalExternal, provenance: .lastUsed)
        let setId = try session.logSet(exercise: ex, entry: SetEntry(repCount: 8, load: load), restSeconds: 90, now: at(90.5), uptime: 590.5)
        let set = try #require(session.exercise(ex)?.sets.first)
        #expect(set.id == setId)
        #expect(set.setIndex == 0)
        #expect(set.startOffsetMs == 60_000)
        #expect(set.endOffsetMs == 90_500)
        #expect(set.startedAt == at(60))
        // Logging confirms what was shown.
        #expect(set.entry.load?.provenance == .userConfirmed)
        #expect(set.entry.repCountSource == .userConfirmed)
        #expect(session.activeSet == nil)
        #expect(session.restTimer?.durationSeconds == 90)
        #expect(session.restTimer?.afterSetId == setId)
    }

    @Test func directLogWithoutStartHasNoStartTime() throws {
        var session = WorkoutSession.start(on: .iphone, now: t0)
        let ex = try session.addExercise(performedExerciseId: "plank")
        try session.logSet(exercise: ex, entry: SetEntry(durationSeconds: 45, side: .both), now: at(30))
        let set = try #require(session.exercise(ex)?.sets.first)
        #expect(set.startedAt == nil)
        #expect(set.startOffsetMs == nil)
        #expect(set.endOffsetMs == nil)
        #expect(session.restTimer == nil)
    }

    @Test func invalidEntriesAreRejected() throws {
        var session = WorkoutSession.start(on: .iphone, now: t0)
        let ex = try session.addExercise(performedExerciseId: "barbell_squat")
        #expect(throws: WorkoutError.invalidEntry([.repsOutOfRange])) {
            try session.logSet(exercise: ex, entry: SetEntry(repCount: -1))
        }
        #expect(throws: WorkoutError.invalidEntry([.nothingRecorded])) {
            try session.logSet(exercise: ex, entry: SetEntry())
        }
        #expect(throws: WorkoutError.invalidEntry([.loadOutOfRange])) {
            try session.logSet(exercise: ex, entry: SetEntry(repCount: 5, load: SetLoad(value: .nan, unit: .kg, semantics: .totalExternal)))
        }
        // A skipped set needs no numbers.
        try session.logSet(exercise: ex, entry: SetEntry(completion: .skipped))
        #expect(session.workingSetCount == 0)
    }

    @Test func editAndDeleteRenumbersSets() throws {
        var session = WorkoutSession.start(on: .iphone, now: t0)
        let ex = try session.addExercise(performedExerciseId: "barbell_squat")
        let a = try session.logSet(exercise: ex, entry: SetEntry(repCount: 5))
        let b = try session.logSet(exercise: ex, entry: SetEntry(repCount: 5))
        let c = try session.logSet(exercise: ex, entry: SetEntry(repCount: 5))
        try session.updateSet(b, entry: SetEntry(repCount: 4, side: .left, isWarmup: true))
        try session.deleteSet(a)
        let sets = try #require(session.exercise(ex)?.sets)
        #expect(sets.map(\.id) == [b, c])
        #expect(sets.map(\.setIndex) == [0, 1])
        #expect(sets[0].entry.repCount == 4)
        #expect(sets[0].entry.side == .left)
        #expect(session.workingSetCount == 1)
        #expect(throws: WorkoutError.unknownSet(a)) { try session.deleteSet(a) }
    }

    @Test func pausesAreExcludedFromActiveDuration() throws {
        var session = WorkoutSession.start(on: .watch, now: t0)
        try session.pause(now: at(600))
        #expect(throws: WorkoutError.invalidTransition(from: .paused, to: .paused)) { try session.pause(now: at(601)) }
        try session.resume(now: at(900))
        #expect(session.activeDuration(at: at(1200)) == 900)
        try session.pause(now: at(1500))
        try session.finish(now: at(1600)) // finish while paused closes the pause
        #expect(session.state == .ended)
        #expect(session.endedAt == at(1600))
        #expect(session.activeDuration(at: at(9999)) == 1200)
    }

    @Test func finishDiscardsUnloggedSetButKeepsLoggedOnes() throws {
        var session = WorkoutSession.start(on: .watch, now: t0, uptime: 0)
        let ex = try session.addExercise(performedExerciseId: "barbell_squat")
        try session.logSet(exercise: ex, entry: SetEntry(repCount: 5))
        try session.beginSet(exercise: ex, now: at(100), uptime: 100)
        try session.finish(now: at(200))
        #expect(session.activeSet == nil)
        #expect(session.allSets.count == 1)
        #expect(throws: WorkoutError.invalidTransition(from: .ended, to: .ending)) { try session.finish() }
        // History corrections stay possible after the end.
        try session.updateSet(session.allSets[0].id, entry: SetEntry(repCount: 6))
        #expect(session.allSets[0].entry.repCount == 6)
    }

    @Test func cannotStartASetWhilePaused() throws {
        var session = WorkoutSession.start(on: .watch, now: t0)
        let ex = try session.addExercise(performedExerciseId: "barbell_squat")
        try session.pause(now: at(10))
        #expect(throws: WorkoutError.notEditable) { try session.beginSet(exercise: ex) }
    }

    @Test func remainingSlotsFollowLoggedSets() throws {
        let (_, day) = pushDay()
        var session = WorkoutSession.start(on: .iphone, now: t0)
        let ex = try session.addExercise(performedExerciseId: "dumbbell_bench_press", slot: day.slots[0])
        #expect(session.remainingSlots(in: day).count == 2)
        try session.logSet(exercise: ex, entry: SetEntry(repCount: 8))
        #expect(session.remainingSlots(in: day).map(\.id) == ["slot_fly"])
        #expect(session.performedExerciseIds == ["dumbbell_bench_press"])
    }

    @Test func chunkAttachmentIsIdempotent() throws {
        var session = WorkoutSession.start(on: .watch, now: t0)
        let ex = try session.addExercise(performedExerciseId: "barbell_squat")
        let set = try session.logSet(exercise: ex, entry: SetEntry(repCount: 5))
        let c1 = UUID(), c2 = UUID()
        try session.attachSensorChunks([c1], to: set)
        try session.attachSensorChunks([c1, c2], to: set)
        #expect(session.allSets[0].sensorChunkIds == [c1, c2])
    }

    @Test func chunksLinkWhetherSealedBeforeOrAfterTheSetIsLogged() throws {
        var session = WorkoutSession.start(on: .watch, now: t0, uptime: 100)
        let ex = try session.addExercise(performedExerciseId: "barbell_squat")
        try session.beginSet(exercise: ex, now: at(10), uptime: 110)
        let early = SensorWindow(id: UUID(), start: 105, end: 114.98)   // sealed mid-set
        let set = try session.logSet(exercise: ex, entry: SetEntry(repCount: 5), now: at(40), uptime: 140)
        session.linkSensorChunks([early])
        let late = SensorWindow(id: UUID(), start: 115, end: 124.98)   // sealed after logging
        let unrelated = SensorWindow(id: UUID(), start: 145, end: 154.98)
        session.linkSensorChunks([early, late, unrelated])
        session.linkSensorChunks([early, late])                          // repeat: no duplicates
        #expect(session.allSets.first { $0.id == set }?.sensorChunkIds == [early.id, late.id])
    }

    @Test func codableRoundTrip() throws {
        let (routine, day) = pushDay()
        var session = WorkoutSession.start(on: .watch, context: RoutineContext(routine: routine, day: day), now: t0, uptime: 10)
        let ex = try session.addExercise(performedExerciseId: "barbell_bench_press", slot: day.slots[0])
        try session.logSet(exercise: ex, entry: SetEntry(repCount: 8, load: SetLoad(value: 62.5, unit: .kg, semantics: .totalExternal)), restSeconds: 120, now: at(50), uptime: 60)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(WorkoutSession.self, from: encoder.encode(session)) == session)
    }
}

@Suite("Rest timer")
struct RestTimerTests {
    @Test func countsDownPausesAndRunsOver() {
        var timer = RestTimer(durationSeconds: 90, startedAt: t0)
        #expect(timer.remaining(at: at(30)) == 60)
        timer.pause(at: at(30))
        #expect(timer.remaining(at: at(100)) == 60)
        timer.resume(at: at(100))
        #expect(timer.remaining(at: at(130)) == 30)
        timer.add(seconds: 15)
        timer.add(seconds: 30)
        #expect(timer.remaining(at: at(130)) == 75)
        #expect(!timer.isFinished(at: at(204)))
        #expect(timer.isFinished(at: at(205)))
        // Overtime is reported, nothing happens automatically.
        #expect(timer.remaining(at: at(215)) == -10)
    }

    @Test func durationStaysInRange() {
        var timer = RestTimer(durationSeconds: 5000, startedAt: t0)
        #expect(timer.durationSeconds == RestDuration.range.upperBound)
        timer.setDuration(30)
        timer.add(seconds: -60)
        #expect(timer.durationSeconds == 0)
    }

    @Test func sessionPauseAlsoPausesRest() throws {
        var session = WorkoutSession.start(on: .watch, now: t0)
        let ex = try session.addExercise(performedExerciseId: "barbell_squat")
        try session.logSet(exercise: ex, entry: SetEntry(repCount: 5), restSeconds: 60, now: at(0))
        try session.pause(now: at(10))
        try session.resume(now: at(70))
        #expect(session.restTimer?.remaining(at: at(70)) == 50)
        session.updateRest { $0.add(seconds: 30) }
        #expect(session.restTimer?.durationSeconds == 90)
        session.skipRest()
        #expect(session.restTimer == nil)
    }
}

@Suite("Set prefill")
struct SetPrefillTests {
    @Test func plannedSlotWhenNoHistory() {
        let (_, day) = pushDay()
        let entry = SetPrefill.suggest(previousInSession: nil, lastUsed: nil, slot: day.slots[0], exercise: nil)
        #expect(entry.repCount == 6)
        #expect(entry.repCountSource == .planned)
        #expect(entry.load?.value == 60)
        #expect(entry.load?.provenance == .planned)
        #expect(entry.side == .both)
    }

    @Test func historyBeatsPlanAndSessionBeatsHistory() {
        let (_, day) = pushDay()
        let history = SetEntry(repCount: 8, load: SetLoad(value: 57.5, unit: .kg, semantics: .totalExternal))
        let fromHistory = SetPrefill.suggest(previousInSession: nil, lastUsed: history, slot: day.slots[0], exercise: nil)
        #expect(fromHistory.load?.value == 57.5)
        #expect(fromHistory.load?.provenance == .lastUsed)
        #expect(fromHistory.repCountSource == .lastUsed)

        let thisSession = SetEntry(repCount: 7, load: SetLoad(value: 62.5, unit: .kg, semantics: .totalExternal), side: .left)
        let fromSession = SetPrefill.suggest(previousInSession: thisSession, lastUsed: history, slot: day.slots[0], exercise: nil)
        #expect(fromSession.load?.value == 62.5)
        #expect(fromSession.repCount == 7)
        #expect(fromSession.side == .left)
    }

    @Test func nothingKnownMeansNoWeight() {
        let entry = SetPrefill.suggest(previousInSession: nil, lastUsed: nil, slot: nil, exercise: nil)
        #expect(entry.load == nil)
    }

    @Test func unilateralDefaultsToUnknownSide() {
        let slot = RoutineSlot(exerciseId: "dumbbell_row", laterality: .unilateral)
        #expect(SetPrefill.suggest(previousInSession: nil, lastUsed: nil, slot: slot, exercise: nil).side == .unknown)
    }
}
