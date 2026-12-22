import Foundation
import Testing
import DomainModels
@testable import Storage
import Catalog

/// Fresh in-memory database with the bundled catalogue.
func seededRepository() throws -> ExerciseCatalogRepository {
    let database = try AppDatabase.inMemory()
    try CatalogSeeder(database: database).syncBundledCatalog()
    return ExerciseCatalogRepository(database: database)
}

@Suite("Bundled catalogue")
struct BundledCatalogTests {
    let seed: ExerciseCatalogSeed

    init() throws {
        seed = try ExerciseCatalogSeed.bundled()
    }

    @Test func hasBroadCoverage() {
        #expect(seed.exercises.count >= 100)
        for modality in [Modality.resistance, .cardio, .calisthenics, .conditioning, .mobility, .recovery, .warmup] {
            #expect(seed.exercises.contains { $0.modality == modality }, "no \(modality) exercise")
        }
    }

    @Test func idsAreStableSnakeCaseAndUnique() {
        let ids = seed.exercises.map(\.id)
        #expect(Set(ids).count == ids.count)
        for id in ids {
            #expect(id.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression) != nil, "bad id \(id)")
        }
    }

    @Test func everyExerciseHasRequiredMetadata() {
        for exercise in seed.exercises {
            #expect(!exercise.equipment.isEmpty, "\(exercise.id) has no equipment")
            #expect(!exercise.movementPattern.isEmpty, "\(exercise.id) has no movement pattern")
            #expect(!exercise.primaryMuscles.isEmpty, "\(exercise.id) has no primary muscle")
            #expect(Set(exercise.primaryMuscles).isDisjoint(with: exercise.secondaryMuscles), "\(exercise.id) lists a muscle twice")
            #expect(exercise.source == .builtin && !exercise.isUserEditable)
            #expect(exercise.displayNameKey == "exercise.\(exercise.id)")
            #expect(exercise.mlClassId == nil, "\(exercise.id): no model exists yet, so no ML class")
            if let rest = exercise.defaultRestSeconds { #expect(RestDuration.range.contains(rest)) }
        }
    }

    /// No name or alias may point at two exercises ("DB curl" vs "Dumbbell bicep curl", PRD §5.3).
    @Test func namesAndAliasesAreUnambiguous() {
        var owner: [String: String] = [:]
        for exercise in seed.exercises {
            for phrase in [exercise.displayName] + exercise.aliases {
                let key = SearchText.normalize(phrase)
                if let other = owner[key], other != exercise.id {
                    Issue.record("“\(phrase)” is used by both \(other) and \(exercise.id)")
                }
                owner[key] = exercise.id
            }
        }
    }

    /// Every name in the PRD §5.3 seed table is findable.
    @Test(arguments: [
        "Barbell bench press", "incline bench press", "dumbbell bench press", "dumbbell fly", "cable fly", "machine chest press",
        "pec deck", "push-up", "incline push-up", "dip",
        "Pull-up", "chin-up", "lat pulldown", "seated cable row", "one-arm dumbbell row", "barbell row", "chest-supported row",
        "machine row", "straight-arm pulldown", "back extension",
        "Overhead press", "dumbbell shoulder press", "Arnold press", "lateral raise", "cable lateral raise", "front raise",
        "reverse fly", "face pull", "machine shoulder press",
        "Barbell curl", "EZ-bar curl", "dumbbell curl", "hammer curl", "incline curl", "cable curl", "preacher curl",
        "triceps pushdown", "overhead triceps extension", "skull crusher", "close-grip bench press",
        "Back squat", "front squat", "goblet squat", "hack squat", "leg press", "leg extension", "split squat",
        "Bulgarian split squat", "walking lunge", "step-up",
        "Romanian deadlift", "conventional deadlift", "sumo deadlift", "leg curl", "hip thrust", "glute bridge",
        "cable pull-through", "good morning", "kettlebell swing", "calf raise",
        "Plank", "side plank", "dead bug", "bird dog", "hanging knee raise", "leg raise", "crunch", "sit-up", "cable crunch",
        "Pallof press", "Russian twist",
        "Treadmill walk", "treadmill run", "outdoor walk", "outdoor run", "stationary cycling", "outdoor cycling", "rowing erg",
        "elliptical", "stair climber", "jump rope", "ski erg",
        "Burpee", "jumping jack", "mountain climber", "box jump", "farmer carry", "suitcase carry", "Turkish get-up",
        "hip flexor stretch", "hamstring stretch", "thoracic rotation", "foam roll",
    ])
    func prdSeedNameIsFindable(name: String) async throws {
        let results = try await seededRepository().search(ExerciseQuery(text: name))
        #expect(!results.isEmpty, "nothing found for “\(name)”")
    }
}

@Suite("Catalogue sync")
struct CatalogSyncTests {
    func exercise(_ id: String, name: String) -> Exercise {
        Exercise(
            id: id, displayName: name, source: .builtin, modality: .resistance, equipment: [.dumbbell],
            movementPattern: [.elbowFlexion], primaryMuscles: [.biceps], laterality: .bilateral,
            trackingMode: .repetition, loadSemantics: .perImplement, wristObservability: .high
        )
    }

    @Test func syncsOnceThenSkipsSameVersion() throws {
        let database = try AppDatabase.inMemory()
        let seeder = CatalogSeeder(database: database)
        let seed = ExerciseCatalogSeed(catalogVersion: 1, exercises: [exercise("a_curl", name: "A Curl")])
        #expect(try seeder.sync(seed) == .synced(from: nil, to: 1, upserted: 1, deactivated: 0))
        #expect(try seeder.sync(seed) == .alreadyCurrent(version: 1))
    }

    @Test func newerVersionUpdatesDeactivatesAndKeepsUserData() async throws {
        let database = try AppDatabase.inMemory()
        let seeder = CatalogSeeder(database: database)
        let repository = ExerciseCatalogRepository(database: database)

        try seeder.sync(ExerciseCatalogSeed(catalogVersion: 1, exercises: [
            exercise("a_curl", name: "A Curl"), exercise("b_curl", name: "B Curl"),
        ]))
        try await repository.setFavorite(true, exerciseId: "a_curl")
        try await repository.markUsed(exerciseId: "a_curl")
        let custom = try await repository.createCustom(CustomExerciseDraft(name: "My Curl", equipment: [.dumbbell], movementPattern: [.elbowFlexion]))

        var renamed = exercise("a_curl", name: "A Curl Renamed")
        renamed.aliases = ["AC"]
        let outcome = try seeder.sync(ExerciseCatalogSeed(catalogVersion: 2, exercises: [renamed]))
        #expect(outcome == .synced(from: 1, to: 2, upserted: 1, deactivated: 1))

        let a = try #require(try await repository.item(id: "a_curl"))
        #expect(a.exercise.displayName == "A Curl Renamed")
        #expect(a.exercise.aliases == ["AC"])
        #expect(a.isFavorite, "favorite must survive a catalogue update")
        #expect(a.lastUsedAt != nil, "usage must survive a catalogue update")

        let b = try #require(try await repository.item(id: "b_curl"))
        #expect(!b.exercise.isActive, "removed built-ins are deactivated, not deleted")

        let all = try await repository.search(ExerciseQuery()).map(\.id)
        #expect(all.contains("a_curl") && all.contains(custom.id) && !all.contains("b_curl"))
    }
}
