// Controlled vocabularies for the exercise library (PRD §5.5, §5.6).
// Raw values are the stored / seeded strings: never rename a case's raw value
// without a data migration.

/// A closed vocabulary whose values are stored as strings and shown with a label.
public protocol ExerciseVocabulary: RawRepresentable, CaseIterable, Codable, Sendable, Hashable, Identifiable
where RawValue == String, AllCases: RandomAccessCollection {
    var displayName: String { get }
}

extension ExerciseVocabulary {
    public var id: String { rawValue }

    /// "stair_climber" → "Stair climber". Cases override `displayName` when this reads badly.
    static func label(from raw: String) -> String {
        let words = raw.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

public enum Modality: String, ExerciseVocabulary {
    case resistance, cardio, conditioning, calisthenics, mobility, recovery, warmup

    public var displayName: String {
        switch self {
        case .warmup: "Warm-up"
        default: Self.label(from: rawValue)
        }
    }
}

public enum Equipment: String, ExerciseVocabulary {
    case barbell
    case ezBar = "ez_bar"
    case trapBar = "trap_bar"
    case dumbbell, kettlebell, cable
    case selectorizedMachine = "selectorized_machine"
    case plateLoadedMachine = "plate_loaded_machine"
    case smithMachine = "smith_machine"
    case bodyweight, band, treadmill, bike, rower, elliptical
    case stairClimber = "stair_climber"
    case jumpRope = "jump_rope"
    /// Not in the PRD's example list; added for the ski erg seed exercise.
    case skiErg = "ski_erg"
    case mat
    case foamRoller = "foam_roller"
    case none, custom

    public var displayName: String {
        switch self {
        case .ezBar: "EZ bar"
        case .selectorizedMachine: "Machine (pin)"
        case .plateLoadedMachine: "Machine (plates)"
        case .none: "No equipment"
        default: Self.label(from: rawValue)
        }
    }
}

public enum Laterality: String, ExerciseVocabulary {
    case bilateral, unilateral, alternating
    case bilateralOrUnilateral = "bilateral_or_unilateral"
    case notApplicable = "not_applicable"

    public var displayName: String {
        switch self {
        case .bilateralOrUnilateral: "Both arms/legs or one side"
        case .bilateral: "Both sides together"
        case .unilateral: "One side at a time"
        case .alternating: "Alternating sides"
        case .notApplicable: "Not applicable"
        }
    }
}

public enum TrackingMode: String, ExerciseVocabulary {
    case repetition, duration, distance, interval, hold
    case manualOnly = "manual_only"

    public var displayName: String {
        switch self {
        case .repetition: "Reps"
        case .manualOnly: "Manual only"
        default: Self.label(from: rawValue)
        }
    }
}

public enum LoadSemantics: String, ExerciseVocabulary {
    case none, bodyweight
    case bodyweightAssisted = "bodyweight_assisted"
    case perImplement = "per_implement"
    case perHand = "per_hand"
    case totalExternal = "total_external"
    case perSide = "per_side"
    case machinePin = "machine_pin"
    case resistanceBand = "resistance_band"
    case userDefined = "user_defined"

    public var displayName: String {
        switch self {
        case .none: "No load"
        case .bodyweight: "Bodyweight"
        case .bodyweightAssisted: "Assistance weight"
        case .perImplement: "Weight of each dumbbell / kettlebell"
        case .perHand: "Weight in each hand"
        case .totalExternal: "Total weight (bar + plates)"
        case .perSide: "Plates per side"
        case .machinePin: "Machine stack (pin)"
        case .resistanceBand: "Band"
        case .userDefined: "Custom"
        }
    }
}

/// How well wrist motion can identify the exercise (PRD §5.1).
public enum WristObservability: String, ExerciseVocabulary {
    case high, medium, low
    case notReliablyObservable = "not_reliably_observable"

    public var displayName: String {
        switch self {
        case .high: "Wrist observable"
        case .medium, .low: "Partially observable"
        case .notReliablyObservable: "Not reliably observable"
        }
    }

    /// Detail-level label that keeps the medium/low distinction.
    public var detailName: String {
        switch self {
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        case .notReliablyObservable: "Not reliably observable"
        }
    }

    /// Recognition is never offered for these classes (PRD §5.1).
    public var allowsPrediction: Bool { self != .notReliablyObservable }
}

public enum ExerciseSource: String, ExerciseVocabulary {
    case builtin, custom, imported

    public var displayName: String {
        switch self {
        case .builtin: "Built-in"
        default: Self.label(from: rawValue)
        }
    }
}

/// Normalized muscle groups (PRD §5.6).
public enum MuscleGroup: String, ExerciseVocabulary {
    case chest
    case upperBack = "upper_back"
    case lats
    case lowerBack = "lower_back"
    case traps
    case frontDelts = "front_delts"
    case sideDelts = "side_delts"
    case rearDelts = "rear_delts"
    case biceps, triceps, forearms, abs, obliques, quads, hamstrings, glutes, adductors, abductors, calves
    case hipFlexors = "hip_flexors"
    case fullBody = "full_body"
    case cardiovascular

    public var displayName: String {
        switch self {
        case .lats: "Lats"
        case .abs: "Abs"
        default: Self.label(from: rawValue)
        }
    }
}

/// Movement patterns. The PRD gives examples but no closed list; this is the
/// project's controlled list. Add cases, never rename raw values.
public enum MovementPattern: String, ExerciseVocabulary {
    case horizontalPush = "horizontal_push"
    case verticalPush = "vertical_push"
    case horizontalPull = "horizontal_pull"
    case verticalPull = "vertical_pull"
    case squat, hinge, lunge
    case elbowFlexion = "elbow_flexion"
    case elbowExtension = "elbow_extension"
    case shoulderAbduction = "shoulder_abduction"
    case shoulderFlexion = "shoulder_flexion"
    case shoulderHorizontalAbduction = "shoulder_horizontal_abduction"
    case shoulderHorizontalAdduction = "shoulder_horizontal_adduction"
    case shoulderExtension = "shoulder_extension"
    case scapularElevation = "scapular_elevation"
    case kneeExtension = "knee_extension"
    case kneeFlexion = "knee_flexion"
    case hipExtension = "hip_extension"
    case hipAbduction = "hip_abduction"
    case hipAdduction = "hip_adduction"
    case anklePlantarFlexion = "ankle_plantar_flexion"
    case coreFlexion = "core_flexion"
    case coreRotation = "core_rotation"
    case coreAntiExtension = "core_anti_extension"
    case coreAntiRotation = "core_anti_rotation"
    case coreAntiLateralFlexion = "core_anti_lateral_flexion"
    case spinalExtension = "spinal_extension"
    case carry
    case olympicLift = "olympic_lift"
    case jump
    case locomotion
    case cyclic
    case fullBody = "full_body"
    case stretch
    case softTissue = "soft_tissue"

    public var displayName: String { Self.label(from: rawValue) }
}
