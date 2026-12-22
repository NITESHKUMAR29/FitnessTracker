import Foundation
import Testing
import DomainModels
@testable import Storage
import Catalog

@Suite("Search and aliases")
struct SearchTests {
    let repository: ExerciseCatalogRepository

    init() throws {
        repository = try seededRepository()
    }

    func firstId(_ text: String) async throws -> String? {
        try await repository.search(ExerciseQuery(text: text)).first?.id
    }

    @Test(arguments: [
        ("DB curl", "dumbbell_bicep_curl"),
        ("dumbbell curl", "dumbbell_bicep_curl"),
        ("RDL", "romanian_deadlift"),
        ("OHP", "overhead_press"),
        ("hex bar deadlift", "trap_bar_deadlift"),
        ("stairmaster", "stair_climber"),
        ("skipping", "jump_rope"),
        ("pushup", "push_up"),
        ("PUSH UP", "push_up"),
        ("push-up", "push_up"),
        ("bench press", "barbell_bench_press"),
        ("squat", "barbell_back_squat"),
    ])
    func aliasesAndNamesFindTheRightExercise(text: String, expected: String) async throws {
        #expect(try await firstId(text) == expected)
    }

    @Test func pluralFindsSingular() async throws {
        let ids = try await repository.search(ExerciseQuery(text: "hammer curls")).map(\.id)
        #expect(ids.first == "hammer_curl")
    }

    @Test func allTokensMustMatch() async throws {
        let ids = try await repository.search(ExerciseQuery(text: "cable curl")).map(\.id)
        #expect(ids.first == "cable_curl")
        #expect(!ids.contains("barbell_curl"))
    }

    @Test func accentsAndPunctuationAreIgnored() async throws {
        #expect(try await firstId("Bulgárian split-squat") == "bulgarian_split_squat")
    }

    @Test func unknownTextReturnsNothing() async throws {
        #expect(try await repository.search(ExerciseQuery(text: "zzz underwater basket")).isEmpty)
    }

    @Test func emptyQueryListsAllActiveAlphabetically() async throws {
        let names = try await repository.search(ExerciseQuery()).map(\.exercise.displayName)
        #expect(names.count == (try ExerciseCatalogSeed.bundled().exercises.count))
        #expect(names == names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    @Test func wildcardCharactersAreLiteral() async throws {
        #expect(try await repository.search(ExerciseQuery(text: "%")).count == (try await repository.search(ExerciseQuery()).count))
        #expect(try await repository.search(ExerciseQuery(text: "_curl")).first?.id != nil)
    }
}

@Suite("Filters")
struct FilterTests {
    let repository: ExerciseCatalogRepository

    init() throws {
        repository = try seededRepository()
    }

    func items(_ query: ExerciseQuery) async throws -> [ExerciseListItem] {
        try await repository.search(query)
    }

    @Test func muscleFilterUsesPrimaryMusclesOnly() async throws {
        let results = try await items(ExerciseQuery(muscles: [.chest]))
        #expect(!results.isEmpty)
        #expect(results.allSatisfy { $0.exercise.primaryMuscles.contains(.chest) })
        #expect(!results.map(\.id).contains("overhead_press"))
        #expect(results.map(\.id).contains("barbell_bench_press"))
    }

    @Test func equipmentFilterMatchesAnyListedEquipment() async throws {
        let results = try await items(ExerciseQuery(equipment: [.kettlebell]))
        #expect(results.allSatisfy { $0.exercise.equipment.contains(.kettlebell) })
        #expect(results.map(\.id).contains("goblet_squat"), "goblet squat lists dumbbell and kettlebell")
    }

    @Test func valuesInOneFacetAreOred() async throws {
        let cable = try await items(ExerciseQuery(equipment: [.cable])).count
        let band = try await items(ExerciseQuery(equipment: [.band])).count
        let both = try await items(ExerciseQuery(equipment: [.cable, .band])).count
        #expect(both > max(cable, band))
        #expect(both <= cable + band)
    }

    @Test func facetsAreAnded() async throws {
        let results = try await items(ExerciseQuery(muscles: [.biceps], equipment: [.cable]))
        #expect(results.map(\.id) == ["cable_curl"])
    }

    @Test func modalityFilter() async throws {
        let results = try await items(ExerciseQuery(modalities: [.cardio]))
        #expect(results.count >= 9)
        #expect(results.allSatisfy { $0.exercise.modality == .cardio })
    }

    @Test func observabilityFilter() async throws {
        let results = try await items(ExerciseQuery(observability: [.notReliablyObservable]))
        #expect(!results.isEmpty)
        #expect(results.allSatisfy { !$0.exercise.wristObservability.allowsPrediction })
    }

    @Test func textAndFiltersCombine() async throws {
        let results = try await items(ExerciseQuery(text: "row", equipment: [.dumbbell]))
        #expect(Set(results.map(\.id)) == ["one_arm_dumbbell_row", "chest_supported_row"])
    }

    @Test func favoritesFilterAndToggle() async throws {
        #expect(try await items(ExerciseQuery(favoritesOnly: true)).isEmpty)
        try await repository.setFavorite(true, exerciseId: "face_pull")
        try await repository.setFavorite(true, exerciseId: "face_pull") // idempotent
        try await repository.setFavorite(true, exerciseId: "plank")
        let favorites = try await items(ExerciseQuery(favoritesOnly: true))
        #expect(Set(favorites.map(\.id)) == ["face_pull", "plank"])
        #expect(favorites.allSatisfy { $0.isFavorite })

        try await repository.setFavorite(false, exerciseId: "plank")
        #expect(try await items(ExerciseQuery(favoritesOnly: true)).map(\.id) == ["face_pull"])
    }

    @Test func favoriteUnknownExerciseThrows() async throws {
        await #expect(throws: ExerciseCatalogError.notFound("nope")) {
            try await repository.setFavorite(true, exerciseId: "nope")
        }
    }

    @Test func recentIsNewestFirstAndCountsUses() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try await repository.markUsed(exerciseId: "plank", at: start)
        try await repository.markUsed(exerciseId: "leg_press", at: start.addingTimeInterval(60))
        try await repository.markUsed(exerciseId: "plank", at: start.addingTimeInterval(120))

        #expect(try await repository.recent().map(\.id) == ["plank", "leg_press"])
        #expect(Set(try await items(ExerciseQuery(recentOnly: true)).map(\.id)) == ["plank", "leg_press"])
        #expect(try await repository.recent(limit: 1).map(\.id) == ["plank"])
    }

    @Test func clearFiltersKeepsText() {
        var query = ExerciseQuery(text: "curl", modalities: [.resistance], favoritesOnly: true)
        #expect(query.hasFilters)
        query.clearFilters()
        #expect(!query.hasFilters && query.text == "curl")
    }
}

@Suite("Custom exercises")
struct CustomExerciseTests {
    let repository: ExerciseCatalogRepository

    init() throws {
        repository = try seededRepository()
    }

    var landmine: CustomExerciseDraft {
        CustomExerciseDraft(
            name: "  Landmine Press ",
            aliases: ["LM press", " ", "landmine press", "lm PRESS"],
            modality: .resistance,
            equipment: [.barbell],
            movementPattern: [.verticalPush],
            primaryMuscles: [.frontDelts],
            secondaryMuscles: [.triceps, .frontDelts],
            laterality: .unilateral,
            trackingMode: .repetition,
            loadSemantics: .totalExternal
        )
    }

    @Test func createdExerciseIsPrivateAndSearchable() async throws {
        let created = try await repository.createCustom(landmine)
        #expect(created.id.hasPrefix("custom_"))
        #expect(created.source == .custom && created.isUserEditable)
        #expect(created.displayName == "Landmine Press")
        #expect(created.aliases == ["LM press"], "blank, name-equal and repeated aliases are dropped")
        #expect(created.secondaryMuscles == [.triceps], "a primary muscle is not repeated as secondary")
        #expect(created.wristObservability == .notReliablyObservable)

        #expect(try await repository.search(ExerciseQuery(text: "lm press")).first?.id == created.id)
        #expect(try await repository.search(ExerciseQuery(customOnly: true)).map(\.id) == [created.id])
        #expect(try await repository.item(id: created.id)?.exercise == created)
    }

    @Test func requiredFieldsAreValidated() async throws {
        let draft = CustomExerciseDraft(name: "   ", defaultRestSeconds: 5000)
        #expect(Set(draft.validate()) == [.missingName, .missingEquipment, .missingMovementPattern, .restOutOfRange])
        await #expect(throws: ExerciseCatalogError.self) { try await repository.createCustom(draft) }
        #expect(try await repository.search(ExerciseQuery(customOnly: true)).isEmpty)
    }

    @Test(arguments: ["Dumbbell Bicep Curl", "db curl", "DB-Curl"])
    func duplicateOfBuiltinNameOrAliasIsRejected(name: String) async throws {
        var draft = landmine
        draft.name = name
        draft.aliases = []
        let issues = try await repository.issues(for: draft, editingId: nil)
        #expect(issues == [.duplicateName(existingId: "dumbbell_bicep_curl", existingName: "Dumbbell Bicep Curl")])
        await #expect(throws: ExerciseCatalogError.invalid(issues)) { try await repository.createCustom(draft) }
    }

    @Test func aliasCollidingWithBuiltinIsRejected() async throws {
        var draft = landmine
        draft.aliases = ["OHP"]
        let issues = try await repository.issues(for: draft, editingId: nil)
        #expect(issues == [.duplicateName(existingId: "overhead_press", existingName: "Overhead Press")])
    }

    @Test func editKeepsIdAndAllowsOwnName() async throws {
        let created = try await repository.createCustom(landmine)
        var draft = CustomExerciseDraft(created)
        #expect(try await repository.issues(for: draft, editingId: created.id).isEmpty, "own name is not a duplicate")

        draft.name = "Landmine Press (half kneeling)"
        draft.trackingMode = .repetition
        draft.defaultRestSeconds = 75
        let updated = try await repository.updateCustom(id: created.id, with: draft)
        #expect(updated.id == created.id)
        let stored = try #require(try await repository.item(id: created.id))
        #expect(stored.exercise.displayName == "Landmine Press (half kneeling)")
        #expect(stored.exercise.defaultRestSeconds == 75)
    }

    @Test func deleteHidesButKeepsRow() async throws {
        let created = try await repository.createCustom(landmine)
        try await repository.setFavorite(true, exerciseId: created.id)
        try await repository.deleteCustom(id: created.id)

        #expect(try await repository.search(ExerciseQuery(text: "landmine press")).isEmpty)
        #expect(try await repository.search(ExerciseQuery(favoritesOnly: true)).isEmpty)
        let row = try #require(try await repository.item(id: created.id))
        #expect(!row.exercise.isActive)

        // The name is free again once the old one is deleted.
        #expect(try await repository.issues(for: landmine, editingId: nil).isEmpty)
    }

    @Test func builtinsCannotBeEditedOrDeleted() async throws {
        await #expect(throws: ExerciseCatalogError.notEditable("plank")) {
            try await repository.updateCustom(id: "plank", with: landmine)
        }
        await #expect(throws: ExerciseCatalogError.notEditable("plank")) {
            try await repository.deleteCustom(id: "plank")
        }
    }
}

@Suite("On-disk persistence")
struct PersistenceTests {
    @Test func customExercisesAndFavoritesSurviveRelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FitTrackTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        let customId: String
        do {
            let repository = ExerciseCatalogRepository(database: try AppDatabase.openOnDisk(directory: folder))
            customId = try await repository.createCustom(CustomExerciseDraft(
                name: "Sled Push", modality: .conditioning, equipment: [.custom], movementPattern: [.locomotion],
                trackingMode: .distance, loadSemantics: .totalExternal
            )).id
            try await repository.setFavorite(true, exerciseId: "face_pull")
            try await repository.markUsed(exerciseId: "leg_press")
        }

        // "Relaunch": open the same file again, which also re-runs migrations and catalogue sync.
        let reopened = ExerciseCatalogRepository(database: try AppDatabase.openOnDisk(directory: folder))
        #expect(try await reopened.item(id: customId)?.exercise.displayName == "Sled Push")
        #expect(try await reopened.search(ExerciseQuery(favoritesOnly: true)).map(\.id) == ["face_pull"])
        #expect(try await reopened.recent().map(\.id) == ["leg_press"])
        #expect(try await reopened.search(ExerciseQuery()).count == (try ExerciseCatalogSeed.bundled().exercises.count) + 1)
    }

    @Test func observationEmitsAfterChanges() async throws {
        let repository = try seededRepository()
        var iterator = repository.observeSearch(ExerciseQuery(favoritesOnly: true)).makeAsyncIterator()
        #expect(try await iterator.next()?.isEmpty == true)
        try await repository.setFavorite(true, exerciseId: "dip")
        #expect(try await iterator.next()?.map(\.id) == ["dip"])
    }
}
