import SwiftUI
import DomainModels
import Storage

/// App-wide owner of "the workout in progress" (FR-002: exactly one).
/// Starts workouts, and re-presents an unfinished one after relaunch.
@MainActor @Observable
final class WorkoutCenter {
    let repository: WorkoutRepository
    private(set) var activeSessionId: UUID?
    private(set) var activeTitle: String?
    var isPresented = false
    var errorMessage: String?
    private var hasPresentedOnLaunch = false

    init(repository: WorkoutRepository) {
        self.repository = repository
    }

    /// Keeps `activeSessionId` in sync with the database. Run once from the root view.
    func observe() async {
        do {
            for try await session in repository.observeActiveSession(source: .iphone) {
                activeSessionId = session?.id
                activeTitle = session?.title
                if session == nil { isPresented = false }
                if session != nil, !hasPresentedOnLaunch {
                    isPresented = true // resume after the app was closed mid-workout
                }
                hasPresentedOnLaunch = true
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func start(context: RoutineContext?, learningState: LearningState) async {
        if activeSessionId != nil {
            isPresented = true
            return
        }
        var session = WorkoutSession.start(on: .iphone, context: context, learningState: learningState, uptime: ProcessInfo.processInfo.systemUptime)
        // The iPhone never records wrist motion.
        session.motionStatus = .off
        do {
            try await repository.start(session)
            activeSessionId = session.id
            activeTitle = session.title
            isPresented = true
        } catch {
            errorMessage = "Couldn't start the workout. \(error.localizedDescription)"
        }
    }
}

extension EnvironmentValues {
    @Entry var workoutRepository: WorkoutRepository?
}
