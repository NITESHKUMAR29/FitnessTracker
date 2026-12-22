import Testing
@testable import DomainModels

@Suite("Workout lifecycle")
struct WorkoutLifecycleTests {
    @Test func happyPath() throws {
        var lifecycle = WorkoutLifecycle()
        try lifecycle.transition(to: .recording)
        try lifecycle.transition(to: .paused)
        try lifecycle.transition(to: .recording)
        try lifecycle.transition(to: .ending)
        try lifecycle.transition(to: .ended)
        #expect(lifecycle.state == .ended)
    }

    @Test func rejectsInvalidTransitions() {
        var lifecycle = WorkoutLifecycle()
        #expect(throws: InvalidTransition<WorkoutLifecycleState>.self) {
            try lifecycle.transition(to: .ended)
        }
        #expect(lifecycle.state == .idle)
    }

    @Test func endedIsTerminal() {
        for next in WorkoutLifecycleState.allCases {
            #expect(!WorkoutLifecycleState.ended.canTransition(to: next))
        }
    }

    @Test func duplicateStartIsRejected() throws {
        var lifecycle = WorkoutLifecycle()
        try lifecycle.transition(to: .recording)
        #expect(throws: InvalidTransition<WorkoutLifecycleState>.self) {
            try lifecycle.transition(to: .recording)
        }
    }

    @Test func activeStates() {
        #expect(WorkoutLifecycleState.allCases.filter(\.isActive) == [.recording, .paused, .ending])
    }
}

@Suite("Learning state")
struct LearningStateTests {
    @Test func lockedModeKeepsNoRawDataAndDoesNotLearn() {
        #expect(!LearningState.lockedInference.persistsRawSensorData)
        #expect(!LearningState.lockedInference.allowsPersonalizationUpdates)
        #expect(LearningState.lockedInference.showsPredictions)
    }

    @Test func calibrationHidesPredictions() {
        #expect(!LearningState.calibration.showsPredictions)
        #expect(LearningState.calibration.persistsRawSensorData)
    }

    @Test func calibrationCannotJumpStraightToLocked() {
        #expect(!LearningState.calibration.canTransition(to: .lockedInference))
    }

    @Test func lockAndResume() {
        #expect(LearningState.activeLearning.canTransition(to: .lockedInference))
        #expect(LearningState.lockedInference.canTransition(to: .activeLearning))
    }
}

@Suite("Preferences")
struct PreferencesTests {
    @Test func calibrationTargets() {
        #expect(CalibrationTarget.allCases.map(\.rawValue) == [10, 15, 20])
        #expect(CalibrationTarget.default == .fifteen)
    }

    @Test func restClamping() {
        #expect(RestDuration.clamped(-5) == 0)
        #expect(RestDuration.clamped(90) == 90)
        #expect(RestDuration.clamped(10_000) == 600)
    }
}
