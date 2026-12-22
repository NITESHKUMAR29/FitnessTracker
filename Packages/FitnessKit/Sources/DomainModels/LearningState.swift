/// Profile learning state (S1 → S2 → S3). Independent of the workout lifecycle.
public enum LearningState: String, Codable, Sendable, CaseIterable {
    case calibration
    case activeLearning
    case lockedInference

    /// Whether high-frequency raw sensor chunks may be written to disk.
    public var persistsRawSensorData: Bool {
        switch self {
        case .calibration, .activeLearning: true
        case .lockedInference: false
        }
    }

    /// Whether predictions are shown to the user.
    public var showsPredictions: Bool {
        self != .calibration
    }

    /// Whether the personalization state may be updated.
    public var allowsPersonalizationUpdates: Bool {
        self == .activeLearning
    }

    public func canTransition(to next: LearningState) -> Bool {
        switch (self, next) {
        case (.calibration, .activeLearning),      // readiness gates met
             (.activeLearning, .lockedInference),  // user locks the model
             (.lockedInference, .activeLearning),  // user resumes learning
             (.activeLearning, .calibration),      // profile reset
             (.lockedInference, .calibration):     // profile reset
            true
        default:
            false
        }
    }

    public var displayName: String {
        switch self {
        case .calibration: "Calibration"
        case .activeLearning: "Active learning"
        case .lockedInference: "Locked"
        }
    }
}
