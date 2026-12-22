import DomainModels

/// UserDefaults keys for on-device preferences. Workout data will live in SQLite.
enum PreferenceKey {
    static let weightUnit = "pref.weightUnit"
    static let dominantHand = "pref.dominantHand"
    static let watchWrist = "pref.watchWrist"
    static let defaultRestSeconds = "pref.defaultRestSeconds"
    static let calibrationTarget = "pref.calibrationTarget"
    static let hapticsEnabled = "pref.hapticsEnabled"
    static let routineAwareRanking = "pref.routineAwareRanking"
    static let learningState = "profile.learningState"
}
