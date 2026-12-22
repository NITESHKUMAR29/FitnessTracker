import Foundation
import GRDB
import DomainModels

/// The bundled built-in catalogue (`exercise_catalog.json`).
public struct ExerciseCatalogSeed: Decodable, Sendable {
    /// Bump whenever the JSON changes so installed apps re-sync.
    public var catalogVersion: Int
    public var schemaVersion: Int
    public var exercises: [Exercise]

    private enum CodingKeys: String, CodingKey { case catalogVersion, schemaVersion, exercises }

    public init(catalogVersion: Int, schemaVersion: Int = Exercise.currentSchemaVersion, exercises: [Exercise]) {
        self.catalogVersion = catalogVersion
        self.schemaVersion = schemaVersion
        self.exercises = exercises
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        catalogVersion = try container.decode(Int.self, forKey: .catalogVersion)
        let version = try container.decode(Int.self, forKey: .schemaVersion)
        schemaVersion = version
        exercises = try container.decode([SeedExercise].self, forKey: .exercises).map { $0.exercise(schemaVersion: version) }
    }

    public static func bundled() throws -> ExerciseCatalogSeed {
        guard let url = Bundle.module.url(forResource: "exercise_catalog", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "exercise_catalog.json"])
        }
        return try JSONDecoder().decode(ExerciseCatalogSeed.self, from: Data(contentsOf: url))
    }
}

/// One seed entry, in the PRD §5.4 field names. Optional fields get defaults.
private struct SeedExercise: Decodable {
    var id: String
    var displayNameKey: String?
    var displayNameFallback: String
    var aliases: [String]?
    var modality: Modality
    var equipment: [Equipment]
    var movementPattern: [MovementPattern]
    var primaryMuscles: [MuscleGroup]
    var secondaryMuscles: [MuscleGroup]?
    var laterality: Laterality
    var trackingMode: TrackingMode
    var loadSemantics: LoadSemantics
    var wristObservability: WristObservability
    var mlClassId: String?
    var repModelFamily: String?
    var defaultRestSeconds: Int?
    var instructions: String?
    var instructionTags: [String]?
    var isActive: Bool?

    func exercise(schemaVersion: Int) -> Exercise {
        Exercise(
            id: id,
            schemaVersion: schemaVersion,
            displayNameKey: displayNameKey,
            displayName: displayNameFallback,
            aliases: aliases ?? [],
            source: .builtin,
            modality: modality,
            equipment: equipment,
            movementPattern: movementPattern,
            primaryMuscles: primaryMuscles,
            secondaryMuscles: secondaryMuscles ?? [],
            laterality: laterality,
            trackingMode: trackingMode,
            loadSemantics: loadSemantics,
            wristObservability: wristObservability,
            mlClassId: mlClassId,
            repModelFamily: repModelFamily,
            defaultRestSeconds: defaultRestSeconds,
            instructions: instructions,
            instructionTags: instructionTags ?? [],
            isUserEditable: false,
            isActive: isActive ?? true
        )
    }
}

/// Brings built-in exercises in the database up to the bundled catalogue version.
/// Custom exercises, favorites and usage are never touched.
public struct CatalogSeeder: Sendable {
    let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    public enum Outcome: Equatable, Sendable {
        case alreadyCurrent(version: Int)
        case synced(from: Int?, to: Int, upserted: Int, deactivated: Int)
    }

    public func syncBundledCatalog() throws {
        _ = try sync(ExerciseCatalogSeed.bundled())
    }

    /// Applies `seed` if it is newer than what is stored. Built-in rows missing from the
    /// seed are deactivated, not deleted, so past workouts keep their exercise.
    @discardableResult
    public func sync(_ seed: ExerciseCatalogSeed, now: Date = Date()) throws -> Outcome {
        try database.writer.write { db in
            let stored = try CatalogStateRecord.fetchOne(db, key: 1)
            if let stored, stored.catalogVersion >= seed.catalogVersion {
                return .alreadyCurrent(version: stored.catalogVersion)
            }

            for exercise in seed.exercises {
                try exercise.save(db, catalogVersion: seed.catalogVersion, now: now)
            }

            let seedIds = seed.exercises.map(\.id)
            let deactivated = try ExerciseRecord
                .filter(ExerciseRecord.Columns.source == ExerciseSource.builtin.rawValue)
                .filter(ExerciseRecord.Columns.isActive == true)
                .filter(!seedIds.contains(ExerciseRecord.Columns.id))
                .updateAll(db, ExerciseRecord.Columns.isActive.set(to: false), Column("updatedAt").set(to: now))

            try CatalogStateRecord(catalogVersion: seed.catalogVersion, syncedAt: now).upsert(db)
            return .synced(from: stored?.catalogVersion, to: seed.catalogVersion, upserted: seed.exercises.count, deactivated: deactivated)
        }
    }
}
