import Foundation

/// A canonical or custom exercise (PRD §5.4).
public struct Exercise: Codable, Sendable, Hashable, Identifiable {
    /// Stable, locale-independent ID such as `barbell_back_squat`, or `custom_<uuid>`.
    public var id: String
    public var schemaVersion: Int
    public var displayNameKey: String
    /// English name used until localization exists.
    public var displayName: String
    public var aliases: [String]
    public var source: ExerciseSource
    public var modality: Modality
    public var equipment: [Equipment]
    public var movementPattern: [MovementPattern]
    public var primaryMuscles: [MuscleGroup]
    public var secondaryMuscles: [MuscleGroup]
    public var laterality: Laterality
    public var trackingMode: TrackingMode
    public var loadSemantics: LoadSemantics
    public var wristObservability: WristObservability
    /// Set only once a trained model has a class for this exercise (M6+).
    public var mlClassId: String?
    public var repModelFamily: String?
    public var defaultRestSeconds: Int?
    public var instructions: String?
    public var instructionTags: [String]
    public var isUserEditable: Bool
    public var isActive: Bool

    public static let currentSchemaVersion = 1

    public init(
        id: String,
        schemaVersion: Int = Exercise.currentSchemaVersion,
        displayNameKey: String? = nil,
        displayName: String,
        aliases: [String] = [],
        source: ExerciseSource,
        modality: Modality,
        equipment: [Equipment],
        movementPattern: [MovementPattern],
        primaryMuscles: [MuscleGroup],
        secondaryMuscles: [MuscleGroup] = [],
        laterality: Laterality,
        trackingMode: TrackingMode,
        loadSemantics: LoadSemantics,
        wristObservability: WristObservability,
        mlClassId: String? = nil,
        repModelFamily: String? = nil,
        defaultRestSeconds: Int? = nil,
        instructions: String? = nil,
        instructionTags: [String] = [],
        isUserEditable: Bool? = nil,
        isActive: Bool = true
    ) {
        self.id = id
        self.schemaVersion = schemaVersion
        self.displayNameKey = displayNameKey ?? "exercise.\(id)"
        self.displayName = displayName
        self.aliases = aliases
        self.source = source
        self.modality = modality
        self.equipment = equipment
        self.movementPattern = movementPattern
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.laterality = laterality
        self.trackingMode = trackingMode
        self.loadSemantics = loadSemantics
        self.wristObservability = wristObservability
        self.mlClassId = mlClassId
        self.repModelFamily = repModelFamily
        self.defaultRestSeconds = defaultRestSeconds
        self.instructions = instructions
        self.instructionTags = instructionTags
        self.isUserEditable = isUserEditable ?? (source != .builtin)
        self.isActive = isActive
    }
}

// MARK: - Custom exercises

/// User input for creating or editing a custom exercise. A custom exercise must
/// have at least name, modality, equipment, movement pattern and tracking mode (PRD §5.4).
public struct CustomExerciseDraft: Sendable, Hashable {
    public var name: String
    public var aliases: [String]
    public var modality: Modality
    public var equipment: Set<Equipment>
    public var movementPattern: Set<MovementPattern>
    public var primaryMuscles: Set<MuscleGroup>
    public var secondaryMuscles: Set<MuscleGroup>
    public var laterality: Laterality
    public var trackingMode: TrackingMode
    public var loadSemantics: LoadSemantics
    /// Defaults to not reliably observable: no prediction claims until there is data.
    public var wristObservability: WristObservability
    public var defaultRestSeconds: Int?
    public var instructions: String

    public init(
        name: String = "",
        aliases: [String] = [],
        modality: Modality = .resistance,
        equipment: Set<Equipment> = [],
        movementPattern: Set<MovementPattern> = [],
        primaryMuscles: Set<MuscleGroup> = [],
        secondaryMuscles: Set<MuscleGroup> = [],
        laterality: Laterality = .bilateral,
        trackingMode: TrackingMode = .repetition,
        loadSemantics: LoadSemantics = .totalExternal,
        wristObservability: WristObservability = .notReliablyObservable,
        defaultRestSeconds: Int? = RestDuration.default,
        instructions: String = ""
    ) {
        self.name = name
        self.aliases = aliases
        self.modality = modality
        self.equipment = equipment
        self.movementPattern = movementPattern
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.laterality = laterality
        self.trackingMode = trackingMode
        self.loadSemantics = loadSemantics
        self.wristObservability = wristObservability
        self.defaultRestSeconds = defaultRestSeconds
        self.instructions = instructions
    }

    /// Prefills the form from an existing custom exercise.
    public init(_ exercise: Exercise) {
        self.init(
            name: exercise.displayName,
            aliases: exercise.aliases,
            modality: exercise.modality,
            equipment: Set(exercise.equipment),
            movementPattern: Set(exercise.movementPattern),
            primaryMuscles: Set(exercise.primaryMuscles),
            secondaryMuscles: Set(exercise.secondaryMuscles),
            laterality: exercise.laterality,
            trackingMode: exercise.trackingMode,
            loadSemantics: exercise.loadSemantics,
            wristObservability: exercise.wristObservability,
            defaultRestSeconds: exercise.defaultRestSeconds,
            instructions: exercise.instructions ?? ""
        )
    }

    public enum Issue: Error, Sendable, Hashable {
        case missingName
        case missingEquipment
        case missingMovementPattern
        case restOutOfRange
        /// Name or alias equals the name or alias of another active exercise.
        case duplicateName(existingId: String, existingName: String)

        public var message: String {
            switch self {
            case .missingName: "Enter a name."
            case .missingEquipment: "Choose at least one piece of equipment."
            case .missingMovementPattern: "Choose at least one movement pattern."
            case .restOutOfRange: "Rest must be between \(RestDuration.range.lowerBound) and \(RestDuration.range.upperBound) seconds."
            case .duplicateName(_, let existingName): "“\(existingName)” already exists. Use it, or pick a different name."
            }
        }
    }

    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Aliases trimmed, without blanks, the name itself, or case-insensitive repeats.
    public var cleanedAliases: [String] {
        var seen: Set<String> = [SearchText.normalize(trimmedName)]
        var result: [String] = []
        for alias in aliases {
            let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = SearchText.normalize(trimmed)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    /// Checks that do not need the database. Duplicate names are checked by the repository.
    public func validate() -> [Issue] {
        var issues: [Issue] = []
        if trimmedName.isEmpty { issues.append(.missingName) }
        if equipment.isEmpty { issues.append(.missingEquipment) }
        if movementPattern.isEmpty { issues.append(.missingMovementPattern) }
        if let rest = defaultRestSeconds, !RestDuration.range.contains(rest) { issues.append(.restOutOfRange) }
        return issues
    }

    /// Builds the stored record. Lists are sorted so saves are deterministic.
    public func makeExercise(id: String) -> Exercise {
        let instructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return Exercise(
            id: id,
            displayName: trimmedName,
            aliases: cleanedAliases,
            source: .custom,
            modality: modality,
            equipment: equipment.sorted { $0.rawValue < $1.rawValue },
            movementPattern: movementPattern.sorted { $0.rawValue < $1.rawValue },
            primaryMuscles: primaryMuscles.sorted { $0.rawValue < $1.rawValue },
            secondaryMuscles: secondaryMuscles.subtracting(primaryMuscles).sorted { $0.rawValue < $1.rawValue },
            laterality: laterality,
            trackingMode: trackingMode,
            loadSemantics: loadSemantics,
            wristObservability: wristObservability,
            defaultRestSeconds: defaultRestSeconds,
            instructions: instructions.isEmpty ? nil : instructions,
            isUserEditable: true
        )
    }

    public static func newCustomId() -> String {
        "custom_" + UUID().uuidString.lowercased()
    }
}

// MARK: - Search text

/// Normalization shared by the search index and the query, so both sides match.
public enum SearchText {
    /// Lowercased, accents removed, punctuation turned into single spaces.
    /// "Push-Up" → "push up", "Café" → "cafe".
    public static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
        var out = ""
        var lastWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                lastWasSpace = false
            } else if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Text stored for an exercise: each name and alias, normalized, plus a copy
    /// without spaces so "pushup" finds "push up".
    public static func index(name: String, aliases: [String], equipment: [Equipment]) -> String {
        let phrases = ([name] + aliases + equipment.map(\.displayName)).map(normalize).filter { !$0.isEmpty }
        var parts: [String] = []
        for phrase in phrases {
            parts.append(phrase)
            if phrase.contains(" ") { parts.append(phrase.replacingOccurrences(of: " ", with: "")) }
        }
        return parts.joined(separator: " | ")
    }

    /// Query tokens. A plural "s" is dropped from longer words so "curls" finds "curl".
    public static func tokens(_ query: String) -> [String] {
        normalize(query).split(separator: " ").map { token in
            if token.count > 3, token.hasSuffix("s"), !token.hasSuffix("ss") { return String(token.dropLast()) }
            return String(token)
        }
    }
}
