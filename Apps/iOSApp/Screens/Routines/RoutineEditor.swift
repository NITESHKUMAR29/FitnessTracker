import SwiftUI
import DomainModels
import Storage

/// Shared state for one routine's screens (detail → day → slot).
/// Every edit is saved right away; if saving fails the edit is rolled back and the reason shown.
@MainActor @Observable
final class RoutineEditor {
    let routineId: String
    private(set) var routine: Routine?
    private(set) var hasLoaded = false
    /// Names and defaults for every exercise the routine uses.
    private(set) var exercises: [String: Exercise] = [:]
    var errorMessage: String?

    private let routines: RoutineRepository
    private let catalog: ExerciseCatalogRepository
    /// Saves run one after another, in edit order.
    private var pendingSave: Task<Void, Never>?
    /// Edits not yet saved. While > 0, database emissions are older than the local draft and are ignored.
    private var unsavedEdits = 0

    init(routineId: String, routines: RoutineRepository, catalog: ExerciseCatalogRepository) {
        self.routineId = routineId
        self.routines = routines
        self.catalog = catalog
    }

    /// Runs for the lifetime of the routine screen.
    func observe() async {
        do {
            for try await value in routines.observeRoutine(id: routineId) {
                if unsavedEdits == 0 { routine = value }
                hasLoaded = true
                await loadExercises()
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func name(of exerciseId: String) -> String {
        exercises[exerciseId]?.displayName ?? "Unknown exercise"
    }

    func day(_ id: String) -> RoutineDay? {
        routine?.days.first { $0.id == id }
    }

    /// Applies `change` locally and saves the whole routine.
    func update(_ change: (inout Routine) -> Void) {
        guard var draft = routine else { return }
        let previous = draft
        change(&draft)
        guard draft != previous else { return }
        routine = draft
        unsavedEdits += 1
        let earlier = pendingSave
        pendingSave = Task {
            await earlier?.value
            await persist(draft, rollbackTo: previous)
        }
    }

    func updateDay(_ dayId: String, _ change: @escaping (inout RoutineDay) -> Void) {
        update { routine in
            guard let index = routine.days.firstIndex(where: { $0.id == dayId }) else { return }
            change(&routine.days[index])
        }
    }

    func updateSlot(dayId: String, slotId: String, _ change: @escaping (inout RoutineSlot) -> Void) {
        updateDay(dayId) { day in
            guard let index = day.slots.firstIndex(where: { $0.id == slotId }) else { return }
            change(&day.slots[index])
        }
    }

    /// Makes the name available before the database round trip.
    func rememberExercise(_ exercise: Exercise) {
        exercises[exercise.id] = exercise
    }

    func addExercise(_ exercise: Exercise, to dayId: String, defaultRestSeconds: Int) {
        exercises[exercise.id] = exercise
        updateDay(dayId) { day in
            day.slots.append(RoutineSlot(exercise: exercise, defaultRestSeconds: defaultRestSeconds))
        }
    }

    func setActive(_ active: Bool) async {
        do {
            try await routines.setActive(id: active ? routineId : nil)
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    func setNextDay(_ dayId: String) async {
        do {
            try await routines.setNextDay(routineId: routineId, dayId: dayId)
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    func substitutes(for exerciseId: String) async -> [ExerciseListItem] {
        (try? await catalog.similar(to: exerciseId)) ?? []
    }

    private func persist(_ draft: Routine, rollbackTo previous: Routine) async {
        defer { unsavedEdits -= 1 }
        do {
            let saved = try await routines.save(draft)
            // Take the stored (trimmed, normalized) version once no newer edit is waiting.
            if unsavedEdits == 1 { routine = saved }
        } catch {
            if routine == draft { routine = previous }
            errorMessage = Self.describe(error)
        }
    }

    private func loadExercises() async {
        guard let ids = routine?.allExerciseIds else { return }
        let missing = ids.subtracting(exercises.keys)
        guard !missing.isEmpty, let found = try? await catalog.exercises(ids: missing) else { return }
        exercises.merge(found) { _, new in new }
    }

    static func describe(_ error: any Error) -> String {
        switch error {
        case RoutineError.invalid(let issues): issues.map(\.message).joined(separator: "\n")
        case RoutineError.archivedCannotBeActive: "Unarchive this routine before making it active."
        case RoutineError.notFound: "This routine or day no longer exists."
        default: error.localizedDescription
        }
    }
}

/// Text field that keeps its own text while typing and saves on submit, focus loss or disappear,
/// so trimming on save never fights the cursor.
struct CommitTextField: View {
    let title: String
    let value: String
    let commit: (String) -> Void

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(_ title: String, value: String, commit: @escaping (String) -> Void) {
        self.title = title
        self.value = value
        self.commit = commit
        _text = State(initialValue: value)
    }

    var body: some View {
        TextField(title, text: $text)
            .focused($isFocused)
            .submitLabel(.done)
            .onSubmit(save)
            .onChange(of: isFocused) { _, focused in if !focused { save() } }
            .onChange(of: value) { _, newValue in if !isFocused { text = newValue } }
            .onDisappear(perform: save)
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            text = value
        } else if trimmed != value {
            commit(trimmed)
        }
    }
}

extension Calendar {
    /// "Monday" for weekday 2.
    func weekdayName(_ weekday: Int) -> String {
        let symbols = standaloneWeekdaySymbols
        return symbols.indices.contains(weekday - 1) ? symbols[weekday - 1] : "–"
    }
}

extension Duration {
    static func restText(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))
    }
}
