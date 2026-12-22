import SwiftUI
import DomainModels
import Storage

/// Editable copy of one workout. Every change is applied locally first, then saved in
/// order; the repository ignores stale writes, so a slow save can never undo a newer one.
@MainActor @Observable
final class WorkoutModel {
    let sessionId: UUID
    private let workouts: WorkoutRepository
    private let catalog: ExerciseCatalogRepository?
    private let routines: RoutineRepository?
    private let chunks: SensorChunkStore?

    private(set) var session: WorkoutSession?
    /// Planned day, when the workout came from a routine that still has it.
    private(set) var plannedDay: RoutineDay?
    private(set) var exercises: [String: Exercise] = [:]
    private(set) var isLoaded = false
    var errorMessage: String?
    private var pendingSave: Task<Void, Never>?

    init(sessionId: UUID, workouts: WorkoutRepository, catalog: ExerciseCatalogRepository?, routines: RoutineRepository?,
         chunks: SensorChunkStore? = nil) {
        self.sessionId = sessionId
        self.chunks = chunks
        self.workouts = workouts
        self.catalog = catalog
        self.routines = routines
    }

    func load() async {
        do {
            session = try await workouts.session(id: sessionId)
            if let session, let routineId = session.routineId, let dayId = session.dayId {
                plannedDay = try await routines?.routine(id: routineId)?.days.first { $0.id == dayId }
            }
            var ids = Set(session?.exercises.flatMap { [$0.performedExerciseId] + ($0.plannedExerciseId.map { [$0] } ?? []) } ?? [])
            ids.formUnion(plannedDay?.slots.flatMap(\.candidateExerciseIds) ?? [])
            await loadExercises(ids)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoaded = true
    }

    private func loadExercises(_ ids: Set<String>) async {
        let missing = ids.subtracting(exercises.keys)
        guard !missing.isEmpty, let found = try? await catalog?.exercises(ids: missing) else { return }
        exercises.merge(found) { _, new in new }
    }

    func name(_ exerciseId: String) -> String {
        exercises[exerciseId]?.displayName ?? exerciseId.replacingOccurrences(of: "_", with: " ").capitalized
    }

    func slot(for exercise: WorkoutExercise) -> RoutineSlot? {
        guard let slotId = exercise.slotId else { return nil }
        return plannedDay?.slots.first { $0.id == slotId }
    }

    var remainingSlots: [RoutineSlot] {
        guard let session else { return [] }
        let added = Set(session.exercises.compactMap(\.slotId))
        return session.remainingSlots(in: plannedDay).filter { !added.contains($0.id) }
    }

    // MARK: Mutations

    /// Applies `change` locally and queues a save. Returns false (and keeps the old state) on error.
    @discardableResult
    func mutate(_ change: (inout WorkoutSession) throws -> Void) -> Bool {
        guard var copy = session else { return false }
        do {
            try change(&copy)
        } catch {
            errorMessage = Self.message(for: error)
            return false
        }
        session = copy
        let previous = pendingSave
        pendingSave = Task { [workouts] in
            await previous?.value
            do { try await workouts.save(copy) } catch { await MainActor.run { self.errorMessage = "Couldn't save. \(error.localizedDescription)" } }
        }
        return true
    }

    func addExercise(_ exercise: Exercise, slot: RoutineSlot?) -> UUID? {
        exercises[exercise.id] = exercise
        var id: UUID?
        mutate { id = try $0.addExercise(performedExerciseId: exercise.id, slot: slot) }
        return id
    }

    /// Corrects the exercise label of a performed exercise (review, M5).
    func correctExercise(_ id: UUID, to exercise: Exercise) {
        exercises[exercise.id] = exercise
        mutate { try $0.changePerformedExercise(id, to: exercise.id) }
    }

    func addPlanned(_ slot: RoutineSlot, exerciseId: String) async -> UUID? {
        await loadExercises([exerciseId])
        var id: UUID?
        mutate { id = try $0.addExercise(performedExerciseId: exerciseId, slot: slot) }
        return id
    }

    func logSet(exercise id: UUID, entry: SetEntry, defaultRest: Int) -> Bool {
        guard let exercise = session?.exercise(id) else { return false }
        let rest = slot(for: exercise)?.restSeconds ?? exercises[exercise.performedExerciseId]?.defaultRestSeconds ?? defaultRest
        return mutate { try $0.logSet(exercise: id, entry: entry, restSeconds: rest, uptime: ProcessInfo.processInfo.systemUptime) }
    }

    /// Prefill: this workout's previous set → last logged set elsewhere → routine plan.
    func prefill(for id: UUID) async -> SetEntry {
        guard let session, let exercise = session.exercise(id) else { return SetEntry() }
        let last = try? await workouts.lastLoggedSet(exerciseId: exercise.performedExerciseId, excludingSession: session.id)
        return SetPrefill.suggest(
            previousInSession: exercise.sets.last(where: \.isWorkingSet)?.entry ?? exercise.sets.last?.entry,
            lastUsed: last?.entry,
            slot: slot(for: exercise),
            exercise: exercises[exercise.performedExerciseId]
        )
    }

    /// Ends the workout and records usage + routine progress once.
    func finish() async -> Bool {
        guard mutate({ try $0.finish() }), let session else { return false }
        await pendingSave?.value
        do {
            try await workouts.complete(session)
            return true
        } catch {
            errorMessage = "Couldn't finish. \(error.localizedDescription)"
            return false
        }
    }

    func discard() async -> Bool {
        await pendingSave?.value
        do {
            try await workouts.delete(id: sessionId)
            // PRD §16.3: deleting a workout also deletes its raw motion data.
            try await chunks?.deleteChunks(sessionId: sessionId)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func waitForSaves() async {
        await pendingSave?.value
    }

    static func message(for error: any Error) -> String {
        switch error {
        case WorkoutError.invalidEntry(let issues):
            issues.map {
                switch $0 {
                case .repsOutOfRange: "Reps must be between 0 and 1000."
                case .durationOutOfRange: "Time must be between 1 second and 24 hours."
                case .loadOutOfRange: "Weight must be between 0 and 2000."
                case .nothingRecorded: "Enter reps or a time, or mark the set as skipped."
                }
            }.joined(separator: "\n")
        case WorkoutError.setInProgress: "Finish the current set first."
        case WorkoutError.notEditable: "Resume the workout first."
        case WorkoutError.invalidTransition: "That isn't possible right now."
        default: error.localizedDescription
        }
    }
}
