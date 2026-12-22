import Foundation
import Testing
import GRDB
import DomainModels
@testable import Storage
import Catalog

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private struct Stores {
    let database: AppDatabase
    let workouts: WorkoutRepository
    let routines: RoutineRepository

    init() throws {
        database = try AppDatabase.inMemory()
        try CatalogSeeder(database: database).syncBundledCatalog()
        workouts = WorkoutRepository(database: database)
        routines = RoutineRepository(database: database)
    }

    func useCount(_ exerciseId: String) async throws -> Int {
        try await database.reader.read { db in
            try Int.fetchOne(db, sql: "SELECT useCount FROM exercise_usage WHERE exerciseId = ?", arguments: [exerciseId]) ?? 0
        }
    }
}

private func benchWorkout(start: Date = t0, reps: Int = 8, kg: Double = 60) throws -> WorkoutSession {
    var session = WorkoutSession.start(on: .iphone, now: start, uptime: 100)
    let ex = try session.addExercise(performedExerciseId: "barbell_bench_press", now: start)
    try session.beginSet(exercise: ex, now: start.addingTimeInterval(10), uptime: 110)
    try session.logSet(exercise: ex, entry: SetEntry(repCount: reps, load: SetLoad(value: kg, unit: .kg, semantics: .totalExternal)),
                       restSeconds: 90, now: start.addingTimeInterval(40), uptime: 140)
    try session.logSet(exercise: ex, entry: SetEntry(repCount: 12, load: SetLoad(value: 20, unit: .kg, semantics: .totalExternal), isWarmup: true),
                       now: start.addingTimeInterval(200))
    return session
}

@Suite("Workout storage")
struct WorkoutStorageTests {
    @Test func aggregateRoundTrips() async throws {
        let stores = try Stores()
        let session = try benchWorkout()
        try await stores.workouts.start(session)
        let loaded = try #require(try await stores.workouts.session(id: session.id))
        #expect(loaded == session)
        #expect(try await stores.workouts.activeSession()?.id == session.id)
    }

    @Test func onlyOneActiveWorkout() async throws {
        let stores = try Stores()
        let first = WorkoutSession.start(on: .iphone, now: t0)
        try await stores.workouts.start(first)
        await #expect(throws: WorkoutStoreError.anotherWorkoutActive(first.id)) {
            try await stores.workouts.start(WorkoutSession.start(on: .iphone, now: at(5)))
        }
        // Starting the same session again is a harmless retry.
        try await stores.workouts.start(first)
    }

    @Test func staleWritesAreIgnored() async throws {
        let stores = try Stores()
        var session = try benchWorkout()
        try await stores.workouts.save(session)
        let older = session
        try session.deleteSet(session.allSets[1].id, now: at(500))
        #expect(try await stores.workouts.save(session))
        #expect(try await !stores.workouts.save(older))
        #expect(try await stores.workouts.session(id: session.id)?.allSets.count == 1)
    }

    @Test func editsReplaceChildren() async throws {
        let stores = try Stores()
        var session = try benchWorkout()
        try await stores.workouts.save(session)
        let ex = try session.addExercise(performedExerciseId: "plank", now: at(300))
        try session.logSet(exercise: ex, entry: SetEntry(durationSeconds: 60), now: at(360))
        try session.removeExercise(session.exercises[0].id, now: at(400))
        try await stores.workouts.save(session)
        let loaded = try #require(try await stores.workouts.session(id: session.id))
        #expect(loaded.exercises.map(\.performedExerciseId) == ["plank"])
        let orphanSets = try await stores.database.reader.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM workout_set s LEFT JOIN workout_exercise e ON e.id = s.workoutExerciseId WHERE e.id IS NULL")
        }
        #expect(orphanSets == 0)
    }

    @Test func completeMarksUsedAndAdvancesRoutineOnce() async throws {
        let stores = try Stores()
        let ppl = try await stores.routines.create(from: try #require(try RoutineTemplate.bundled().first { $0.templateId == "push_pull_legs" }), now: t0)
        try await stores.routines.setActive(id: ppl.id, now: t0)
        let context = try #require(try await stores.routines.activeContext(on: t0))
        #expect(context.day.id == ppl.days[0].id)

        var session = WorkoutSession.start(on: .iphone, context: context, now: t0)
        let slot = context.day.slots[0]
        let ex = try session.addExercise(performedExerciseId: slot.exerciseId, slot: slot, now: t0)
        try session.logSet(exercise: ex, entry: SetEntry(repCount: 8), now: at(60))
        try await stores.workouts.start(session)
        try session.finish(now: at(3600))
        try await stores.workouts.complete(session)
        try await stores.workouts.complete(session) // retry must not double count

        #expect(try await stores.useCount(slot.exerciseId) == 1)
        let routine = try #require(try await stores.routines.routine(id: ppl.id))
        #expect(routine.nextDayId == ppl.days[1].id)
        #expect(try await stores.workouts.activeSession() == nil)
        #expect(try await stores.workouts.history().map(\.id) == [session.id])
    }

    @Test func emptyWorkoutDoesNotAdvanceRoutine() async throws {
        let stores = try Stores()
        let ppl = try await stores.routines.create(from: try #require(try RoutineTemplate.bundled().first { $0.templateId == "push_pull_legs" }), now: t0)
        try await stores.routines.setActive(id: ppl.id, now: t0)
        let context = try #require(try await stores.routines.activeContext(on: t0))
        var session = WorkoutSession.start(on: .iphone, context: context, now: t0)
        try session.finish(now: at(60))
        try await stores.workouts.complete(session)
        #expect(try await stores.routines.activeContext(on: t0)?.day.id == ppl.days[0].id)
    }

    @Test func historySurvivesRoutineDeletion() async throws {
        let stores = try Stores()
        let ppl = try await stores.routines.create(from: try #require(try RoutineTemplate.bundled().first { $0.templateId == "push_pull_legs" }), now: t0)
        try await stores.routines.setActive(id: ppl.id, now: t0)
        let context = try #require(try await stores.routines.activeContext(on: t0))
        var session = WorkoutSession.start(on: .iphone, context: context, now: t0)
        let ex = try session.addExercise(performedExerciseId: context.day.slots[0].exerciseId, slot: context.day.slots[0], now: t0)
        try session.logSet(exercise: ex, entry: SetEntry(repCount: 5), now: at(30))
        try session.finish(now: at(60))
        try await stores.workouts.complete(session)
        try await stores.routines.delete(id: ppl.id)
        let loaded = try #require(try await stores.workouts.session(id: session.id))
        #expect(loaded.routineName == ppl.name)
        #expect(loaded.allSets.count == 1)
    }

    @Test func lastLoggedSetSkipsWarmupsAndCurrentSession() async throws {
        let stores = try Stores()
        var old = try benchWorkout(start: t0, reps: 8, kg: 60)
        try old.finish(now: at(600))
        try await stores.workouts.complete(old)
        var newer = try benchWorkout(start: at(86_400), reps: 6, kg: 65)
        try await stores.workouts.start(newer)

        let fromAny = try #require(try await stores.workouts.lastLoggedSet(exerciseId: "barbell_bench_press"))
        #expect(fromAny.entry.load?.value == 65)  // warm-up at 20 kg is ignored
        let fromOthers = try #require(try await stores.workouts.lastLoggedSet(exerciseId: "barbell_bench_press", excludingSession: newer.id))
        #expect(fromOthers.entry.load?.value == 60)
        #expect(fromOthers.sessionId == old.id)
        #expect(try await stores.workouts.lastLoggedSet(exerciseId: "plank") == nil)
        try newer.finish(now: at(90_000))
    }

    @Test func deleteRemovesEverything() async throws {
        let stores = try Stores()
        let session = try benchWorkout()
        try await stores.workouts.save(session)
        try await stores.workouts.delete(id: session.id)
        let counts = try await stores.database.reader.read { db in
            try ["workout_session", "workout_exercise", "workout_set"].map { try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \($0)") ?? -1 }
        }
        #expect(counts == [0, 0, 0])
    }

    @Test func persistsAcrossReopen() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "fittrack-db-\(UUID().uuidString)", directoryHint: .isDirectory)
        let session = try benchWorkout()
        do {
            let db = try AppDatabase.openOnDisk(directory: dir)
            try await WorkoutRepository(database: db).start(session)
        }
        let reopened = try AppDatabase.openOnDisk(directory: dir)
        #expect(try await WorkoutRepository(database: reopened).activeSession() == session)
    }
}
