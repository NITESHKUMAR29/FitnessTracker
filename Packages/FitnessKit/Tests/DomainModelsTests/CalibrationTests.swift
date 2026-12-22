import Foundation
import Testing
@testable import DomainModels

private let day0 = Date(timeIntervalSince1970: 1_800_000_000)
private let good = MotionCoverage(chunkCount: 120, sampleCount: 60_000, gapCount: 3, bytes: 1, seconds: 1200, meanRateHz: 49.8)

/// A finished Watch workout of `minutes` with `sets` timed, chunk-linked sets of one exercise.
private func watchWorkout(_ exerciseId: String = "barbell_back_squat", sets: Int = 3, minutes: Double = 30, start: Date = day0) throws -> WorkoutSession {
    var session = WorkoutSession.start(on: .watch, now: start, uptime: 0)
    let ex = try session.addExercise(performedExerciseId: exerciseId, now: start)
    for i in 0..<sets {
        let t = Double(i) * 120
        try session.beginSet(exercise: ex, now: start.addingTimeInterval(t), uptime: t)
        let id = try session.logSet(exercise: ex, entry: SetEntry(repCount: 5), now: start.addingTimeInterval(t + 30), uptime: t + 30)
        try session.attachSensorChunks([UUID()], to: id)
    }
    try session.finish(now: start.addingTimeInterval(minutes * 60))
    return session
}

@Suite("Calibration readiness")
struct CalibrationTests {
    @Test func goodSessionIsValid() throws {
        let result = SessionCalibration.evaluate(try watchWorkout(), coverage: good)
        #expect(result.issues == [])
        #expect(result.labeledSets == 3)
    }

    @Test func invalidReasonsAreReported() throws {
        let short = SessionCalibration.evaluate(try watchWorkout(minutes: 6), coverage: good)
        #expect(short.issues.contains(.tooShort(minutes: 6)))

        let noMotion = SessionCalibration.evaluate(try watchWorkout(), coverage: .empty)
        #expect(noMotion.issues.contains(.noMotion))

        let slow = MotionCoverage(chunkCount: 10, sampleCount: 1000, gapCount: 0, bytes: 1, seconds: 1200, meanRateHz: 25)
        #expect(SessionCalibration.evaluate(try watchWorkout(), coverage: slow).issues == [.lowSampleRate(hz: 25)])

        let sparse = MotionCoverage(chunkCount: 10, sampleCount: 1000, gapCount: 0, bytes: 1, seconds: 300, meanRateHz: 50)
        #expect(SessionCalibration.evaluate(try watchWorkout(), coverage: sparse).issues == [.lowMotionCoverage(percent: 17)])

        var excluded = try watchWorkout()
        excluded.setExcludedFromCalibration(true)
        #expect(SessionCalibration.evaluate(excluded, coverage: good).issues == [.excludedByUser])
    }

    @Test func uncertainAndExcludedSetsAreNotLabels() throws {
        var session = try watchWorkout(sets: 2)
        try session.setLabelStatus(.uncertain, for: session.allSets[0].id)
        try session.setLabelStatus(.excluded, for: session.allSets[1].id)
        let result = SessionCalibration.evaluate(session, coverage: good)
        #expect(result.labeledSets == 0)
        #expect(result.issues == [.noLabeledSets])
    }

    @Test func untimedSetsAreNotLabels() throws {
        var session = WorkoutSession.start(on: .watch, now: day0, uptime: 0)
        let ex = try session.addExercise(performedExerciseId: "plank", now: day0)
        try session.logSet(exercise: ex, entry: SetEntry(durationSeconds: 60), now: day0.addingTimeInterval(60))
        #expect(!session.allSets[0].isTrainingLabel)
    }

    @Test func exerciseNeedsFiveSetsThreeSessionsTwoDays() throws {
        let oneDay: TimeInterval = 86_400
        // 3 sessions, but all on the same day → not eligible.
        let sameDay = try (0..<3).map { try watchWorkout(sets: 2, start: day0.addingTimeInterval(Double($0) * 3600)) }
        var report = CalibrationReport.build(sessions: sameDay, coverage: coverageFor(sameDay), target: 15)
        #expect(report.exercises.first?.labeledSets == 6)
        #expect(report.exercises.first?.isEligible == false)

        // Spread over two days → eligible.
        let spread = try (0..<3).map { try watchWorkout(sets: 2, start: day0.addingTimeInterval(Double($0) * oneDay / 2)) }
        report = CalibrationReport.build(sessions: spread, coverage: coverageFor(spread), target: 3)
        #expect(report.exercises.first?.isEligible == true)
        #expect(report.validSessionCount == 3)
        #expect(report.isReadyForSuggestions)
    }

    @Test func sessionGoalAloneIsNotEnough() throws {
        // Many valid sessions, but each a different exercise with too few sets.
        let ids = ["a", "b", "c", "d"]
        let sessions = try ids.enumerated().map { try watchWorkout($1, sets: 1, start: day0.addingTimeInterval(Double($0) * 86_400)) }
        let report = CalibrationReport.build(sessions: sessions, coverage: coverageFor(sessions), target: 3)
        #expect(report.validSessionCount == 4)
        #expect(!report.isReadyForSuggestions)
    }

    @Test func correctionChangesTheLabel() throws {
        var session = try watchWorkout("barbell_back_squat")
        try session.changePerformedExercise(session.exercises[0].id, to: "barbell_front_squat")
        let report = CalibrationReport.build(sessions: [session], coverage: [session.id: good], target: 15)
        #expect(report.exercises.map(\.exerciseId) == ["barbell_front_squat"])
    }

    @Test func olderSnapshotsWithoutNewFieldsStillDecode() throws {
        let session = try watchWorkout()
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as! [String: Any]
        json.removeValue(forKey: "excludedFromCalibration")
        var exercises = json["exercises"] as! [[String: Any]]
        var sets = exercises[0]["sets"] as! [[String: Any]]
        sets[0].removeValue(forKey: "labelStatus")
        exercises[0]["sets"] = sets
        json["exercises"] = exercises
        let decoded = try JSONDecoder().decode(WorkoutSession.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.allSets[0].labelStatus == .confirmed)
        #expect(!decoded.excludedFromCalibration)
    }

    private func coverageFor(_ sessions: [WorkoutSession]) -> [UUID: MotionCoverage] {
        Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, good) })
    }
}
