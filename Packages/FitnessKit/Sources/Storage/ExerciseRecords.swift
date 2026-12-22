import Foundation
import GRDB
import DomainModels

// Row types for the exercise tables. Internal: the app only sees `Exercise`.

struct ExerciseRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "exercise"

    var id: String
    var schemaVersion: Int
    var displayNameKey: String
    var displayName: String
    var source: ExerciseSource
    var modality: Modality
    var movementPattern: [MovementPattern]
    var laterality: Laterality
    var trackingMode: TrackingMode
    var loadSemantics: LoadSemantics
    var wristObservability: WristObservability
    var mlClassId: String?
    var repModelFamily: String?
    var defaultRestSeconds: Int?
    var instructions: String?
    var instructionTags: [String]
    var isUserEditable: Bool
    var isActive: Bool
    var searchText: String
    var catalogVersion: Int?
    var createdAt: Date
    var updatedAt: Date

    enum Columns {
        static let id = Column(CodingKeys.id)
        static let displayName = Column(CodingKeys.displayName)
        static let source = Column(CodingKeys.source)
        static let modality = Column(CodingKeys.modality)
        static let wristObservability = Column(CodingKeys.wristObservability)
        static let isActive = Column(CodingKeys.isActive)
        static let searchText = Column(CodingKeys.searchText)
    }

    init(_ exercise: Exercise, catalogVersion: Int?, createdAt: Date, updatedAt: Date) {
        id = exercise.id
        schemaVersion = exercise.schemaVersion
        displayNameKey = exercise.displayNameKey
        displayName = exercise.displayName
        source = exercise.source
        modality = exercise.modality
        movementPattern = exercise.movementPattern
        laterality = exercise.laterality
        trackingMode = exercise.trackingMode
        loadSemantics = exercise.loadSemantics
        wristObservability = exercise.wristObservability
        mlClassId = exercise.mlClassId
        repModelFamily = exercise.repModelFamily
        defaultRestSeconds = exercise.defaultRestSeconds
        instructions = exercise.instructions
        instructionTags = exercise.instructionTags
        isUserEditable = exercise.isUserEditable
        isActive = exercise.isActive
        searchText = SearchText.index(name: exercise.displayName, aliases: exercise.aliases, equipment: exercise.equipment)
        self.catalogVersion = catalogVersion
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    func exercise(aliases: [String], equipment: [Equipment], primary: [MuscleGroup], secondary: [MuscleGroup]) -> Exercise {
        Exercise(
            id: id,
            schemaVersion: schemaVersion,
            displayNameKey: displayNameKey,
            displayName: displayName,
            aliases: aliases,
            source: source,
            modality: modality,
            equipment: equipment,
            movementPattern: movementPattern,
            primaryMuscles: primary,
            secondaryMuscles: secondary,
            laterality: laterality,
            trackingMode: trackingMode,
            loadSemantics: loadSemantics,
            wristObservability: wristObservability,
            mlClassId: mlClassId,
            repModelFamily: repModelFamily,
            defaultRestSeconds: defaultRestSeconds,
            instructions: instructions,
            instructionTags: instructionTags,
            isUserEditable: isUserEditable,
            isActive: isActive
        )
    }
}

struct ExerciseAliasRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "exercise_alias"
    var exerciseId: String
    var position: Int
    var alias: String
}

struct ExerciseEquipmentRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "exercise_equipment"
    var exerciseId: String
    var equipment: Equipment
    var position: Int
}

struct ExerciseMuscleRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "exercise_muscle"
    enum Role: String, Codable, Sendable { case primary, secondary }
    var exerciseId: String
    var muscle: MuscleGroup
    var role: Role
    var emphasisPercent: Int?
    var position: Int
}

struct ExerciseFavoriteRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "exercise_favorite"
    var exerciseId: String
    var createdAt: Date
}

struct ExerciseUsageRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "exercise_usage"
    var exerciseId: String
    var lastUsedAt: Date
    var useCount: Int
}

struct CatalogStateRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "catalog_state"
    var id = 1
    var catalogVersion: Int
    var syncedAt: Date
}

// Vocabulary enums are stored as their raw strings.
extension Modality: DatabaseValueConvertible {}
extension Equipment: DatabaseValueConvertible {}
extension Laterality: DatabaseValueConvertible {}
extension TrackingMode: DatabaseValueConvertible {}
extension LoadSemantics: DatabaseValueConvertible {}
extension WristObservability: DatabaseValueConvertible {}
extension ExerciseSource: DatabaseValueConvertible {}
extension MuscleGroup: DatabaseValueConvertible {}

// MARK: - Writing a full exercise

extension Exercise {
    /// Inserts or updates the exercise row and replaces its aliases, equipment and muscles.
    /// Uses an upsert, never delete + insert, so favorites and usage rows (which
    /// cascade on delete) survive.
    func save(_ db: Database, catalogVersion: Int?, now: Date) throws {
        let existing = try ExerciseRecord.fetchOne(db, key: id)
        let record = ExerciseRecord(self, catalogVersion: catalogVersion, createdAt: existing?.createdAt ?? now, updatedAt: now)
        try record.upsert(db)

        try ExerciseAliasRecord.filter(Column("exerciseId") == id).deleteAll(db)
        try ExerciseEquipmentRecord.filter(Column("exerciseId") == id).deleteAll(db)
        try ExerciseMuscleRecord.filter(Column("exerciseId") == id).deleteAll(db)

        for (index, alias) in aliases.enumerated() {
            try ExerciseAliasRecord(exerciseId: id, position: index, alias: alias).insert(db)
        }
        for (index, item) in equipment.enumerated() {
            try ExerciseEquipmentRecord(exerciseId: id, equipment: item, position: index).insert(db)
        }
        for (index, muscle) in primaryMuscles.enumerated() {
            try ExerciseMuscleRecord(exerciseId: id, muscle: muscle, role: .primary, position: index).insert(db)
        }
        for (index, muscle) in secondaryMuscles.enumerated() where !primaryMuscles.contains(muscle) {
            try ExerciseMuscleRecord(exerciseId: id, muscle: muscle, role: .secondary, position: index).insert(db)
        }
    }
}
