public enum WeightUnit: String, Codable, Sendable, CaseIterable, Identifiable {
    case kg
    case lb

    public var id: String { rawValue }
    public var displayName: String { rawValue }
}

public enum Hand: String, Codable, Sendable, CaseIterable, Identifiable {
    case left
    case right

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        }
    }
}

/// Number of valid sessions before predictions can turn on. Session count alone
/// never unlocks an exercise class; per-exercise coverage gates also apply.
public enum CalibrationTarget: Int, Codable, Sendable, CaseIterable, Identifiable {
    case ten = 10
    case fifteen = 15
    case twenty = 20

    public static let `default`: CalibrationTarget = .fifteen

    public var id: Int { rawValue }
}

public enum RestDuration {
    public static let `default` = 90
    public static let range = 0...600

    public static func clamped(_ seconds: Int) -> Int {
        min(max(seconds, range.lowerBound), range.upperBound)
    }
}
