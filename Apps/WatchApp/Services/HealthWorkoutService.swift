import Foundation
import HealthKit

/// HKWorkoutSession + HKLiveWorkoutBuilder lifecycle (PRD §10.4 steps 1 and 5).
/// The session keeps the app running in the background so motion capture continues.
@MainActor
final class HealthWorkoutService: NSObject {
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private(set) var lastError: String?

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    var isRunning: Bool { session != nil }

    /// Asks once; returns whether workouts may be saved. Denial means manual-only mode (FR-001).
    func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }
        let share: Set<HKSampleType> = [HKObjectType.workoutType()]
        let read: Set<HKObjectType> = [HKObjectType.workoutType(), HKQuantityType(.heartRate)]
        do {
            try await store.requestAuthorization(toShare: share, read: read)
        } catch {
            lastError = error.localizedDescription
            return false
        }
        return store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
    }

    /// Must be called while the app is in the foreground.
    func start(at date: Date) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
        session.delegate = self
        self.session = session
        self.builder = builder
        session.startActivity(with: date)
        try await builder.beginCollection(at: date)
    }

    /// Re-attaches to a workout session that survived an app relaunch.
    func recover() async -> Bool {
        guard isAvailable, let session = try? await store.recoverActiveWorkoutSession() else { return false }
        session.delegate = self
        self.session = session
        builder = session.associatedWorkoutBuilder()
        return true
    }

    func pause() { session?.pause() }
    func resume() { session?.resume() }

    /// Ends the session and saves the workout to Health. Errors are kept, never thrown:
    /// the logged sets are already safe in the local queue.
    func end(at date: Date) async {
        guard let session else { return }
        session.end()
        do {
            try await builder?.endCollection(at: date)
            _ = try await builder?.finishWorkout()
        } catch {
            lastError = error.localizedDescription
        }
        self.session = nil
        builder = nil
    }
}

extension HealthWorkoutService: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.lastError = message }
    }
}
