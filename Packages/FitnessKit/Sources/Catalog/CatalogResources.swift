import Foundation
import DomainModels

// Bundled, read-only catalogue data shared by the iPhone database and the Watch.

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

// MARK: - Templates

/// A bundled starter routine (`routine_templates.json`). Instantiating it creates fresh IDs.
public struct RoutineTemplate: Decodable, Sendable, Hashable, Identifiable {
    public var templateId: String
    public var name: String
    public var summary: String
    public var splitType: SplitType
    public var schedule: RoutineSchedule
    public var days: [Day]

    public var id: String { templateId }

    public struct Day: Decodable, Sendable, Hashable {
        public var name: String
        public var weekday: Int?
        public var slots: [Slot]
    }

    public struct Slot: Decodable, Sendable, Hashable {
        public var exerciseId: String
        public var alternatives: [String]?
        public var targetSets: Int
        public var repRange: RepRange?
        public var targetDurationSeconds: Int?
        public var restSeconds: Int?
        /// Template-local superset label; consecutive slots with the same label are one superset.
        public var superset: String?
    }

    public var exerciseIds: Set<String> {
        Set(days.flatMap { $0.slots.flatMap { [$0.exerciseId] + ($0.alternatives ?? []) } })
    }

    public static func bundled() throws -> [RoutineTemplate] {
        struct File: Decodable { var templates: [RoutineTemplate] }
        guard let url = Bundle.module.url(forResource: "routine_templates", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "routine_templates.json"])
        }
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).templates
    }

    /// A new routine from this template. Laterality and default rest come from each exercise.
    public func makeRoutine(exercises: [String: Exercise], defaultRestSeconds: Int, now: Date) -> Routine {
        let days = days.map { day in
            var groups: [String: String] = [:]
            let slots = day.slots.map { item -> RoutineSlot in
                let exercise = exercises[item.exerciseId]
                let laterality = exercise?.laterality ?? .bilateral
                return RoutineSlot(
                    exerciseId: item.exerciseId,
                    alternatives: item.alternatives ?? [],
                    targetSets: item.targetSets,
                    repRange: item.repRange,
                    targetDurationSeconds: item.targetDurationSeconds,
                    restSeconds: item.restSeconds ?? exercise?.defaultRestSeconds ?? defaultRestSeconds,
                    laterality: laterality,
                    repCountMeaning: RepCountMeaning.default(for: laterality),
                    supersetGroupId: item.superset.map { label in
                        if let existing = groups[label] { return existing }
                        let fresh = RoutineID.newSuperset()
                        groups[label] = fresh
                        return fresh
                    }
                )
            }
            return RoutineDay(name: day.name, weekday: day.weekday, slots: slots)
        }
        return Routine(name: name, splitType: splitType, schedule: schedule, days: days, createdAt: now, updatedAt: now)
    }
}

