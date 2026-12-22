/// Lifecycle of a single workout session.
public enum WorkoutLifecycleState: String, Codable, Sendable, CaseIterable {
    case idle
    case recording
    case paused
    case ending
    case ended

    public func canTransition(to next: WorkoutLifecycleState) -> Bool {
        switch (self, next) {
        case (.idle, .recording),
             (.recording, .paused),
             (.recording, .ending),
             (.paused, .recording),
             (.paused, .ending),
             (.ending, .ended):
            true
        default:
            false
        }
    }

    /// Whether a session in this state counts toward the single-active-session invariant.
    public var isActive: Bool {
        switch self {
        case .recording, .paused, .ending: true
        case .idle, .ended: false
        }
    }
}

public struct InvalidTransition<State: Sendable>: Error, Sendable {
    public let from: State
    public let to: State
}

/// Value-type state machine that rejects invalid transitions.
public struct WorkoutLifecycle: Sendable, Equatable {
    public private(set) var state: WorkoutLifecycleState

    public init(state: WorkoutLifecycleState = .idle) {
        self.state = state
    }

    public mutating func transition(to next: WorkoutLifecycleState) throws {
        guard state.canTransition(to: next) else {
            throw InvalidTransition(from: state, to: next)
        }
        state = next
    }
}
