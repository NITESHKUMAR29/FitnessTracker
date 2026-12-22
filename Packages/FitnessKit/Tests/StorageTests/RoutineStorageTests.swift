import Foundation
import Testing
import DomainModels
@testable import Storage
import Catalog

struct Repositories {
    let routines: RoutineRepository
    let exercises: ExerciseCatalogRepository

    init(database: AppDatabase) {
        routines = RoutineRepository(database: database)
        exercises = ExerciseCatalogRepository(database: database)
    }

    static func seeded() throws -> Repositories {
        let database = try AppDatabase.inMemory()
        try CatalogSeeder(database: database).syncBundledCatalog()
        return Repositories(database: database)
    }
}

func template(_ id: String) throws -> RoutineTemplate {
    try #require(try RoutineTemplate.bundled().first { $0.templateId == id })
}

@Suite("Routine templates")
struct RoutineTemplateTests {
    @Test func coverThePRDSplits() throws {
        let splits = Set(try RoutineTemplate.bundled().map(\.splitType))
        #expect(splits == [.pushPullLegs, .upperLower, .fullBody, .broSplit])
    }

    @Test func everyTemplateExerciseExistsInTheCatalogue() throws {
        let catalogue = Set(try ExerciseCatalogSeed.bundled().exercises.map(\.id))
        for template in try RoutineTemplate.bundled() {
            let missing = template.exerciseIds.subtracting(catalogue)
            #expect(missing.isEmpty, "\(template.templateId) uses unknown \(missing)")
        }
    }

    @Test(arguments: ["push_pull_legs", "upper_lower", "full_body", "bro_split"])
    func instantiatesIntoAValidRoutine(id: String) async throws {
        let repos = try Repositories.seeded()
        let routine = try await repos.routines.create(from: try template(id))
        #expect(routine.validate().isEmpty)
        #expect(!routine.isActive)
        let stored = try #require(try await repos.routines.routine(id: routine.id))
        #expect(stored == routine)
    }

    @Test func instantiationUsesExerciseDefaults() async throws {
        let repos = try Repositories.seeded()
        let routine = try await repos.routines.create(from: try template("upper_lower"), defaultRestSeconds: 77)
        let lowerA = try #require(routine.days.first { $0.name == "Lower A" })
        let lunge = try #require(lowerA.slots.first { $0.exerciseId == "walking_lunge" })
        #expect(lunge.laterality == .alternating && lunge.repCountMeaning == .totalRepetitions)
        #expect(lunge.restSeconds == 90, "rest comes from the exercise when the template has none")
        let plank = try #require(lowerA.slots.first { $0.exerciseId == "plank" })
        #expect(plank.repRange == nil && plank.targetDurationSeconds == 45)

        let upperA = routine.days[0]
        let labels = upperA.supersetLabels
        #expect(labels.count == 2 && Set(labels.values) == ["A"], "curl + pushdown superset")
    }

    @Test func twoInstancesShareNoIds() async throws {
        let repos = try Repositories.seeded()
        let a = try await repos.routines.create(from: try template("full_body"))
        let b = try await repos.routines.create(from: try template("full_body"))
        #expect(a.id != b.id)
        #expect(Set(a.days.map(\.id)).isDisjoint(with: b.days.map(\.id)))
    }
}

@Suite("Routine repository")
struct RoutineRepositoryTests {
    let repos: Repositories

    init() throws {
        repos = try Repositories.seeded()
    }

    @Test func createEditAndReload() async throws {
        var routine = try await repos.routines.createBlank(name: "  My Split ")
        #expect(routine.name == "My Split")
        #expect(routine.days.count == 1)

        routine.days[0].name = "Heavy day"
        routine.days[0].slots = [
            RoutineSlot(exerciseId: "barbell_back_squat", alternatives: ["hack_squat"], targetSets: 5, repRange: RepRange(min: 5, max: 5),
                        targetLoad: TargetLoad(value: 100, unit: .kg, semantics: .totalExternal), restSeconds: 180, tempo: "3-1-1"),
            RoutineSlot(exerciseId: "plank", targetSets: 3, targetDurationSeconds: 60),
        ]
        routine.days.append(RoutineDay(name: "Light day", supersetRest: .afterEachExercise))
        try await repos.routines.save(routine)

        let stored = try #require(try await repos.routines.routine(id: routine.id))
        #expect(stored.days.map(\.name) == ["Heavy day", "Light day"])
        #expect(stored.days[0].slots == routine.days[0].slots)
        #expect(stored.days[1].supersetRest == .afterEachExercise)
        #expect(stored.updatedAt >= stored.createdAt)
    }

    @Test func reorderingPersists() async throws {
        var routine = try await repos.routines.create(from: try template("push_pull_legs"))
        routine.moveDays(fromOffsets: [2], toOffset: 0)
        routine.days[1].moveSlots(fromOffsets: [0], toOffset: 3)
        try await repos.routines.save(routine)
        let stored = try #require(try await repos.routines.routine(id: routine.id))
        #expect(stored.days.map(\.name) == ["Legs", "Push", "Pull"])
        #expect(stored.days[1].slots.map(\.exerciseId) == routine.days[1].slots.map(\.exerciseId))
        #expect(stored.days[1].slots[2].exerciseId == "barbell_bench_press")
    }

    @Test func rejectsInvalidAndUnknownExercises() async throws {
        var routine = try await repos.routines.createBlank(name: "R")
        let bad = RoutineSlot(exerciseId: "not_real", alternatives: ["also_fake"])
        routine.days[0].slots = [bad]
        await #expect(throws: RoutineError.invalid([
            .unknownExercise(slotId: bad.id, exerciseId: "not_real"), .unknownExercise(slotId: bad.id, exerciseId: "also_fake"),
        ])) {
            try await repos.routines.save(routine)
        }
        routine.name = ""
        routine.days[0].slots = []
        await #expect(throws: RoutineError.invalid([.missingName])) { try await repos.routines.save(routine) }
    }

    @Test func onlyOneRoutineIsActive() async throws {
        let a = try await repos.routines.create(from: try template("push_pull_legs"))
        let b = try await repos.routines.create(from: try template("upper_lower"))
        try await repos.routines.setActive(id: a.id)
        #expect(try await repos.routines.activeRoutine()?.id == a.id)
        try await repos.routines.setActive(id: b.id)
        #expect(try await repos.routines.activeRoutine()?.id == b.id)
        #expect(try await repos.routines.routines().filter(\.isActive).map(\.id) == [b.id])
        #expect(try await repos.routines.routines().first?.id == b.id, "active routine is listed first")

        // Saving a routine with isActive = true also takes over.
        var again = try #require(try await repos.routines.routine(id: a.id))
        again.isActive = true
        try await repos.routines.save(again)
        #expect(try await repos.routines.activeRoutine()?.id == a.id)

        try await repos.routines.setActive(id: nil)
        #expect(try await repos.routines.activeRoutine() == nil)
    }

    @Test func archiveDeactivatesAndBlocksActivation() async throws {
        let routine = try await repos.routines.create(from: try template("full_body"))
        try await repos.routines.setActive(id: routine.id)
        try await repos.routines.setArchived(true, id: routine.id)
        let stored = try #require(try await repos.routines.routine(id: routine.id))
        #expect(stored.isArchived && !stored.isActive)
        await #expect(throws: RoutineError.archivedCannotBeActive) { try await repos.routines.setActive(id: routine.id) }
        try await repos.routines.setArchived(false, id: routine.id)
        try await repos.routines.setActive(id: routine.id)
        #expect(try await repos.routines.activeRoutine()?.id == routine.id)
    }

    @Test func duplicateIsIndependent() async throws {
        let original = try await repos.routines.create(from: try template("push_pull_legs"))
        try await repos.routines.setActive(id: original.id)
        var copy = try await repos.routines.duplicate(id: original.id)
        #expect(copy.name == "Push Pull Legs copy" && !copy.isActive)

        copy.days.removeLast()
        try await repos.routines.save(copy)
        #expect(try await repos.routines.routine(id: original.id)?.days.count == 3)
        #expect(try await repos.routines.routine(id: copy.id)?.days.count == 2)
        #expect(try await repos.routines.activeRoutine()?.id == original.id)
    }

    @Test func deleteRemovesDaysAndSlots() async throws {
        let routine = try await repos.routines.create(from: try template("bro_split"))
        try await repos.routines.delete(id: routine.id)
        #expect(try await repos.routines.routine(id: routine.id) == nil)
        let leftovers = try await repos.routines.database.reader.read { db in
            try Int.fetchOne(db, sql: "SELECT (SELECT COUNT(*) FROM routine_day) + (SELECT COUNT(*) FROM routine_slot)")
        }
        #expect(leftovers == 0)
        await #expect(throws: RoutineError.notFound(routine.id)) { try await repos.routines.delete(id: routine.id) }
    }

    @Test func nextDayAndAdvance() async throws {
        let routine = try await repos.routines.create(from: try template("push_pull_legs"))
        try await repos.routines.setActive(id: routine.id)
        let push = routine.days[0], pull = routine.days[1], legs = routine.days[2]

        #expect(try await repos.routines.activeContext()?.day.id == push.id)
        try await repos.routines.setNextDay(routineId: routine.id, dayId: legs.id)
        #expect(try await repos.routines.activeContext()?.day.id == legs.id)
        try await repos.routines.advance(routineId: routine.id, completedDayId: legs.id)
        #expect(try await repos.routines.activeContext()?.day.id == push.id)
        try await repos.routines.advance(routineId: routine.id, completedDayId: push.id)
        #expect(try await repos.routines.activeContext()?.day.id == pull.id)

        await #expect(throws: RoutineError.notFound("nope")) {
            try await repos.routines.setNextDay(routineId: routine.id, dayId: "nope")
        }
    }

    @Test func noActiveRoutineMeansFreeWorkout() async throws {
        _ = try await repos.routines.create(from: try template("push_pull_legs"))
        #expect(try await repos.routines.activeContext() == nil)
    }

    @Test func contextCandidatesComeFromTheDay() async throws {
        let routine = try await repos.routines.create(from: try template("push_pull_legs"))
        try await repos.routines.setActive(id: routine.id)
        let context = try #require(try await repos.routines.activeContext())
        #expect(context.candidateExerciseIds.prefix(2) == ["barbell_bench_press", "overhead_press"])
        #expect(context.candidateExerciseIds.contains("machine_chest_press"))
        #expect(!context.candidateExerciseIds.contains("barbell_back_squat"), "only today's day")
    }

    @Test func observationSeesChanges() async throws {
        var iterator = repos.routines.observeRoutines().makeAsyncIterator()
        #expect(try await iterator.next()?.isEmpty == true)
        let routine = try await repos.routines.createBlank(name: "Watched")
        #expect(try await iterator.next()?.map(\.id) == [routine.id])
    }

    @Test func persistsThroughRelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FitTrackRoutines-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved: Routine
        do {
            let repository = RoutineRepository(database: try AppDatabase.openOnDisk(directory: folder))
            saved = try await repository.create(from: try template("upper_lower"))
            try await repository.setActive(id: saved.id)
        }
        let reopened = RoutineRepository(database: try AppDatabase.openOnDisk(directory: folder))
        let stored = try #require(try await reopened.activeRoutine())
        #expect(stored.id == saved.id && stored.days == saved.days)
    }
}

@Suite("Substitutes")
struct SubstituteTests {
    @Test func similarExercisesShareMovementOrMuscles() async throws {
        let repos = try Repositories.seeded()
        let similar = try await repos.exercises.similar(to: "barbell_bench_press", limit: 8).map(\.id)
        #expect(!similar.contains("barbell_bench_press"))
        #expect(similar.prefix(4).contains("dumbbell_bench_press"))
        #expect(similar.contains("machine_chest_press"))
        #expect(!similar.contains("barbell_back_squat"))
    }

    @Test func unknownExerciseHasNoSubstitutes() async throws {
        let repos = try Repositories.seeded()
        #expect(try await repos.exercises.similar(to: "nope").isEmpty)
    }
}
