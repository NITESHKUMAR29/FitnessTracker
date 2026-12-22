import SwiftUI
import DesignSystem
import DomainModels
import Storage

struct HistoryView: View {
    @Environment(\.workoutRepository) private var workouts
    @State private var sessions: [WorkoutSession] = []
    @State private var hasLoaded = false

    var body: some View {
        NavigationStack {
            Group {
                if sessions.isEmpty && hasLoaded {
                    EmptyStateView(
                        systemImage: "clock.arrow.circlepath",
                        title: "No workouts yet",
                        message: "Finished workouts and their sets will show here."
                    )
                } else {
                    List(sessions) { session in
                        NavigationLink(value: session.id) { HistoryRow(session: session) }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(DSColor.background)
            .navigationTitle("History")
            .navigationDestination(for: UUID.self) { WorkoutDetailView(sessionId: $0) }
            .task {
                guard let workouts else { hasLoaded = true; return }
                do {
                    for try await list in workouts.observeHistory() {
                        sessions = list
                        hasLoaded = true
                    }
                } catch {}
            }
        }
    }
}

private struct HistoryRow: View {
    let session: WorkoutSession

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack {
                Text(session.title)
                    .font(DSFont.body.weight(.semibold))
                    .foregroundStyle(DSColor.primaryText)
                Spacer()
                Image(systemName: session.sourceDevice == .watch ? "applewatch" : "iphone")
                    .foregroundStyle(DSColor.secondaryText)
                    .accessibilityLabel("Logged on \(session.sourceDevice.displayName)")
            }
            Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                .font(DSFont.caption)
                .foregroundStyle(DSColor.secondaryText)
            Text([WorkoutFormat.duration(session.activeDuration(at: session.endedAt ?? session.startedAt)),
                  "\(session.exercises.filter { !$0.sets.isEmpty }.count) exercises",
                  "\(session.workingSetCount) sets"].joined(separator: " · "))
                .font(DSFont.caption)
                .foregroundStyle(DSColor.secondaryText)
        }
    }
}

/// A finished workout. Sets can still be corrected or deleted.
struct WorkoutDetailView: View {
    let sessionId: UUID

    @Environment(\.workoutRepository) private var workouts
    @Environment(\.exerciseRepository) private var catalog
    @Environment(\.routineRepository) private var routines
    @Environment(\.sensorChunkStore) private var chunkStore
    @Environment(\.dismiss) private var dismiss
    @State private var model: WorkoutModel?
    @State private var setSheet: SetSheetRequest?
    @State private var confirmDelete = false
    @State private var correcting: WorkoutExercise?
    @State private var coverage: MotionCoverage?

    var body: some View {
        Group {
            if let model, let session = model.session {
                List {
                    Section {
                        LabeledContent("Started", value: session.startedAt.formatted(date: .abbreviated, time: .shortened))
                        LabeledContent("Duration", value: WorkoutFormat.duration(session.activeDuration(at: session.endedAt ?? .now)))
                        if let routine = session.routineName { LabeledContent("Routine", value: routine) }
                        LabeledContent("Logged on", value: session.sourceDevice.displayName)
                        LabeledContent("Wrist motion", value: motionText(session))
                    }
                    if session.sourceDevice == .watch {
                        Section {
                            Toggle("Use for calibration", isOn: Binding(
                                get: { !session.excludedFromCalibration },
                                set: { use in model.mutate { $0.setExcludedFromCalibration(!use) } }
                            ))
                        } footer: {
                            Text("Long-press a set to mark it Uncertain or Excluded. Tap ⟳ to correct the exercise. Only confirmed sets are used for learning.")
                        }
                    }
                    ForEach(session.exercises.filter { !$0.sets.isEmpty }) { exercise in
                        ExerciseSetsSection(
                            model: model, exercise: exercise,
                            onTapSet: { set in
                                setSheet = SetSheetRequest(workoutExerciseId: exercise.id, setId: set.id, entry: set.entry)
                            },
                            onChangeExercise: { correcting = exercise },
                            onLabelStatus: { set, status in model.mutate { try $0.setLabelStatus(status, for: set.id) } }
                        )
                    }
                    Section {
                        Button("Delete workout", role: .destructive) { confirmDelete = true }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .navigationTitle(session.title)
                .sheet(item: $setSheet) { request in
                    SetEntrySheet(
                        title: "Edit set",
                        exercise: session.exercise(request.workoutExerciseId).flatMap { model.exercises[$0.performedExerciseId] },
                        initial: request.entry,
                        saveTitle: "Save"
                    ) { entry in
                        model.mutate { try $0.updateSet(request.setId!, entry: entry) } ? nil : model.takeError()
                    } onDelete: {
                        model.mutate { try $0.deleteSet(request.setId!) }
                    }
                }
                .sheet(item: $correcting) { exercise in
                    ExercisePickerView(title: "Correct exercise", excluding: [exercise.performedExerciseId]) { picked in
                        model.correctExercise(exercise.id, to: picked)
                    }
                }
                .confirmationDialog("Delete this workout?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete workout", role: .destructive) {
                        Task { if await model.discard() { dismiss() } }
                    }
                } message: {
                    Text("Its sets are removed from History. This can't be undone.")
                }
            } else if model?.isLoaded == true {
                EmptyStateView(systemImage: "questionmark.circle", title: "Workout not found", message: "It may have been deleted.")
            } else {
                ProgressView()
            }
        }
        .background(DSColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard model == nil, let workouts else { return }
            let model = WorkoutModel(sessionId: sessionId, workouts: workouts, catalog: catalog, routines: routines, chunks: chunkStore)
            self.model = model
            await model.load()
            coverage = try? await chunkStore?.coverage(sessionId: sessionId)
        }
    }

    private func motionText(_ session: WorkoutSession) -> String {
        guard let coverage, coverage.chunkCount > 0 else { return session.motionStatus.displayName }
        return "\(coverage.chunkCount) chunks · \(Int(coverage.meanRateHz.rounded())) Hz · \(coverage.gapCount) gaps"
    }
}
