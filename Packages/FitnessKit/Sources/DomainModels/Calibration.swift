import Foundation

// S1 calibration progress (PRD §7.2). Counts what is real; never reports accuracy.

/// Totals of received wrist-motion data for one workout.
public struct MotionCoverage: Sendable, Hashable {
    public var chunkCount: Int
    public var sampleCount: Int
    public var gapCount: Int
    public var bytes: Int
    /// Covered monotonic seconds (sum of chunk spans).
    public var seconds: Double
    /// Sample-weighted delivered rate.
    public var meanRateHz: Double

    public init(chunkCount: Int, sampleCount: Int, gapCount: Int, bytes: Int, seconds: Double, meanRateHz: Double) {
        self.chunkCount = chunkCount
        self.sampleCount = sampleCount
        self.gapCount = gapCount
        self.bytes = bytes
        self.seconds = seconds
        self.meanRateHz = meanRateHz
    }

    public static let empty = MotionCoverage(chunkCount: 0, sampleCount: 0, gapCount: 0, bytes: 0, seconds: 0, meanRateHz: 0)

    /// Gaps per minute of covered motion.
    public var gapsPerMinute: Double { seconds > 0 ? Double(gapCount) / (seconds / 60) : 0 }
}

/// Thresholds; initial values from the PRD, to be tuned with real data.
public struct CalibrationPolicy: Sendable, Hashable {
    public var minActiveMinutes: Double = 10
    /// Share of active time covered by motion chunks.
    public var minMotionCoverage: Double = 0.5
    public var minRateHz: Double = 40
    public var maxGapsPerMinute: Double = 30
    public var minSetsPerExercise = 5
    public var minSessionsPerExercise = 3
    public var minDaysPerExercise = 2

    public init() {}
    public static let `default` = CalibrationPolicy()
}

/// Why a workout doesn't count as a valid calibration session.
public enum SessionIssue: Sendable, Hashable {
    case notEnded
    case excludedByUser
    case tooShort(minutes: Int)
    case noMotion
    case lowMotionCoverage(percent: Int)
    case lowSampleRate(hz: Int)
    case tooManyGaps
    case noLabeledSets

    public var message: String {
        switch self {
        case .notEnded: "Not finished"
        case .excludedByUser: "Excluded by you"
        case .tooShort(let minutes): "Only \(minutes) min active (needs 10)"
        case .noMotion: "No wrist motion recorded"
        case .lowMotionCoverage(let percent): "Motion covers only \(percent)% of the workout"
        case .lowSampleRate(let hz): "Motion rate \(hz) Hz is too low"
        case .tooManyGaps: "Too many gaps in motion data"
        case .noLabeledSets: "No confirmed sets with motion"
        }
    }
}

public struct SessionCalibration: Sendable, Hashable, Identifiable {
    public var sessionId: UUID
    public var startedAt: Date
    public var title: String
    public var activeMinutes: Double
    public var coverage: MotionCoverage
    public var labeledSets: Int
    public var issues: [SessionIssue]

    public var id: UUID { sessionId }
    public var isValid: Bool { issues.isEmpty }

    public static func evaluate(_ session: WorkoutSession, coverage: MotionCoverage, policy: CalibrationPolicy = .default) -> SessionCalibration {
        var issues: [SessionIssue] = []
        let end = session.endedAt ?? session.updatedAt
        let active = session.activeDuration(at: end)
        if session.state != .ended { issues.append(.notEnded) }
        if session.excludedFromCalibration { issues.append(.excludedByUser) }
        if active < policy.minActiveMinutes * 60 { issues.append(.tooShort(minutes: Int(active / 60))) }
        if coverage.chunkCount == 0 {
            issues.append(.noMotion)
        } else {
            let share = active > 0 ? coverage.seconds / active : 0
            if share < policy.minMotionCoverage { issues.append(.lowMotionCoverage(percent: Int((share * 100).rounded()))) }
            if coverage.meanRateHz < policy.minRateHz { issues.append(.lowSampleRate(hz: Int(coverage.meanRateHz.rounded()))) }
            if coverage.gapsPerMinute > policy.maxGapsPerMinute { issues.append(.tooManyGaps) }
        }
        let labeled = session.allSets.filter(\.isTrainingLabel).count
        if labeled == 0 { issues.append(.noLabeledSets) }
        return SessionCalibration(
            sessionId: session.id, startedAt: session.startedAt, title: session.title,
            activeMinutes: active / 60, coverage: coverage, labeledSets: labeled, issues: issues
        )
    }
}

/// Labeled-data coverage of one exercise across valid sessions.
public struct ExerciseCalibration: Sendable, Hashable, Identifiable {
    public var exerciseId: String
    public var labeledSets: Int
    public var sessions: Int
    public var days: Int
    public var isEligible: Bool

    public var id: String { exerciseId }
}

public struct CalibrationReport: Sendable, Hashable {
    public var target: Int
    public var sessions: [SessionCalibration]
    public var exercises: [ExerciseCalibration]

    public var validSessionCount: Int { sessions.filter(\.isValid).count }
    public var eligibleExercises: [ExerciseCalibration] { exercises.filter(\.isEligible) }
    /// Session goal met and at least one exercise has enough data (PRD §7.2: never sessions alone).
    public var isReadyForSuggestions: Bool { validSessionCount >= target && !eligibleExercises.isEmpty }

    public static func build(
        sessions: [WorkoutSession],
        coverage: [UUID: MotionCoverage],
        target: Int,
        policy: CalibrationPolicy = .default,
        calendar: Calendar = .current
    ) -> CalibrationReport {
        let evaluated = sessions.map { SessionCalibration.evaluate($0, coverage: coverage[$0.id] ?? .empty, policy: policy) }
        let valid = Set(evaluated.filter(\.isValid).map(\.sessionId))

        var sets: [String: Int] = [:]
        var sessionIds: [String: Set<UUID>] = [:]
        var days: [String: Set<DateComponents>] = [:]
        for session in sessions where valid.contains(session.id) {
            for exercise in session.exercises {
                let count = exercise.sets.filter(\.isTrainingLabel).count
                guard count > 0 else { continue }
                let id = exercise.performedExerciseId
                sets[id, default: 0] += count
                sessionIds[id, default: []].insert(session.id)
                days[id, default: []].insert(calendar.dateComponents([.year, .month, .day], from: session.startedAt))
            }
        }
        let exercises = sets.keys.map { id in
            let s = sets[id] ?? 0, n = sessionIds[id]?.count ?? 0, d = days[id]?.count ?? 0
            return ExerciseCalibration(
                exerciseId: id, labeledSets: s, sessions: n, days: d,
                isEligible: s >= policy.minSetsPerExercise && n >= policy.minSessionsPerExercise && d >= policy.minDaysPerExercise
            )
        }
        .sorted { ($0.labeledSets, $1.exerciseId) > ($1.labeledSets, $0.exerciseId) }
        return CalibrationReport(target: target, sessions: evaluated, exercises: exercises)
    }
}
