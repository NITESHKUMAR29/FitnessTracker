import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// Opens the set sheet for logging a new set or editing an existing one.
struct SetSheetRequest: Identifiable {
    let id = UUID()
    let workoutExerciseId: UUID
    let setId: UUID?
    let entry: SetEntry
}

/// The workout in progress on iPhone: manual logging, rest timer, routine plan (PRD §12).
struct ActiveWorkoutView: View {
    let sessionId: UUID

    @Environment(WorkoutCenter.self) private var center
    @Environment(PhoneSyncService.self) private var sync
    @Environment(\.workoutRepository) private var workouts
    @Environment(\.exerciseRepository) private var catalog
    @Environment(\.routineRepository) private var routines
    @Environment(\.sensorChunkStore) private var chunkStore
    @AppStorage(PreferenceKey.defaultRestSeconds) private var defaultRest = RestDuration.default

    @State private var model: WorkoutModel?
    @State private var setSheet: SetSheetRequest?
    @State private var showPicker = false
    @State private var confirmFinish = false
    @State private var slotChoice: RoutineSlot?

    var body: some View {
        NavigationStack {
            Group {
                if let model, let session = model.session {
                    content(model, session)
                } else if model?.isLoaded == true {
                    EmptyStateView(systemImage: "exclamationmark.triangle", title: "Workout not found",
                                   message: "It may have been finished on another screen.")
                } else {
                    ProgressView()
                }
            }
            .background(DSColor.background)
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            guard model == nil, let workouts else { return }
            let model = WorkoutModel(sessionId: sessionId, workouts: workouts, catalog: catalog, routines: routines, chunks: chunkStore)
            self.model = model
            await model.load()
            if let index = DebugLaunch.openSetSheetExerciseIndex, let exercise = model.session?.exercises[safe: index] {
                await openLogSheet(model, exercise.id)
            }
        }
    }

    @ViewBuilder
    private func content(_ model: WorkoutModel, _ session: WorkoutSession) -> some View {
        List {
            Section { header(session) }

            if let timer = session.restTimer, session.state == .recording || session.state == .paused {
                Section {
                    RestBanner(timer: timer) { action in
                        switch action {
                        case .pause: model.mutate { s in s.updateRest { $0.pause(at: .now) } }
                        case .resume: model.mutate { s in s.updateRest { $0.resume(at: .now) } }
                        case .add(let seconds): model.mutate { s in s.updateRest { $0.add(seconds: seconds) } }
                        case .skip: model.mutate { $0.skipRest() }
                        }
                    }
                }
            }

            ForEach(session.exercises) { exercise in
                ExerciseSetsSection(model: model, exercise: exercise) { set in
                    setSheet = SetSheetRequest(workoutExerciseId: exercise.id, setId: set.id, entry: set.entry)
                } onLog: {
                    Task { await openLogSheet(model, exercise.id) }
                } onRemove: {
                    model.mutate { try $0.removeExercise(exercise.id) }
                }
            }

            let remaining = model.remainingSlots
            if !remaining.isEmpty {
                Section("Up next") {
                    ForEach(remaining) { slot in
                        Button {
                            if slot.alternatives.isEmpty {
                                Task { await start(slot, exerciseId: slot.exerciseId, model) }
                            } else {
                                slotChoice = slot
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                                Text(model.name(slot.exerciseId))
                                    .font(DSFont.body)
                                    .foregroundStyle(DSColor.primaryText)
                                Text(SlotSummary.text(slot))
                                    .font(DSFont.caption)
                                    .foregroundStyle(DSColor.secondaryText)
                            }
                        }
                    }
                }
            }

            Section {
                Button("Add exercise", systemImage: "plus") { showPicker = true }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .navigationTitle(session.title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Minimize", systemImage: "chevron.down") {
                    Task {
                        await model.waitForSaves()
                        center.isPresented = false
                    }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if session.state == .paused {
                    Button("Resume", systemImage: "play.fill") { model.mutate { try $0.resume() } }
                } else {
                    Button("Pause", systemImage: "pause.fill") { model.mutate { try $0.pause() } }
                }
                Button("Finish") { confirmFinish = true }
                    .fontWeight(.semibold)
            }
        }
        .confirmationDialog(
            session.workingSetCount == 0 ? "No sets logged yet" : "Finish workout?",
            isPresented: $confirmFinish, titleVisibility: .visible
        ) {
            if session.workingSetCount > 0 {
                Button("Finish workout") {
                    Task {
                        if await model.finish() {
                            center.isPresented = false
                            await sync.pushContext()
                        }
                    }
                }
            }
            Button("Discard workout", role: .destructive) {
                Task { if await model.discard() { center.isPresented = false } }
            }
        } message: {
            Text(session.workingSetCount == 0
                 ? "Discarding deletes this workout."
                 : "\(session.workingSetCount) working sets will be saved to History.")
        }
        .confirmationDialog("Which exercise?", isPresented: Binding(get: { slotChoice != nil }, set: { if !$0 { slotChoice = nil } }),
                            titleVisibility: .visible, presenting: slotChoice) { slot in
            ForEach(slot.candidateExerciseIds, id: \.self) { id in
                Button(model.name(id) + (id == slot.exerciseId ? " (planned)" : "")) {
                    Task { await start(slot, exerciseId: id, model) }
                }
            }
        }
        .sheet(item: $setSheet) { request in
            setSheetView(request, model)
        }
        .sheet(isPresented: $showPicker) {
            ExercisePickerView(title: "Add exercise", excluding: Set(session.exercises.map(\.performedExerciseId))) { exercise in
                if let id = model.addExercise(exercise, slot: nil) {
                    Task { await openLogSheet(model, id) }
                }
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private func header(_ session: WorkoutSession) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: DSSpacing.s) {
                HStack(alignment: .firstTextBaseline) {
                    Text(WorkoutFormat.clock(session.activeDuration(at: context.date)))
                        .font(DSFont.displayValue.monospacedDigit())
                        .foregroundStyle(DSColor.primaryText)
                        .accessibilityLabel("Elapsed \(WorkoutFormat.duration(session.activeDuration(at: context.date)))")
                    Spacer()
                    if session.state == .paused {
                        StatusPill("Paused", systemImage: "pause.circle", kind: .warning)
                    } else {
                        StatusPill("In progress", systemImage: "record.circle", kind: .accent)
                    }
                }
                Text([session.routineName, "\(session.workingSetCount) sets", "Logged on iPhone"].compactMap { $0 }.joined(separator: " · "))
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.secondaryText)
            }
        }
    }

    private func setSheetView(_ request: SetSheetRequest, _ model: WorkoutModel) -> some View {
        let exercise = model.session?.exercise(request.workoutExerciseId)
        let name = exercise.map { model.name($0.performedExerciseId) } ?? "Set"
        return SetEntrySheet(
            title: request.setId == nil ? name : "Edit set",
            exercise: exercise.flatMap { model.exercises[$0.performedExerciseId] },
            initial: request.entry,
            saveTitle: request.setId == nil ? "Log set" : "Save"
        ) { entry in
            if let setId = request.setId {
                return model.mutate { try $0.updateSet(setId, entry: entry) } ? nil : model.takeError()
            }
            return model.logSet(exercise: request.workoutExerciseId, entry: entry, defaultRest: defaultRest) ? nil : model.takeError()
        } onDelete: { [setId = request.setId] in
            if let setId { model.mutate { try $0.deleteSet(setId) } }
        }
        .presentationDetents([.large])
    }

    private func start(_ slot: RoutineSlot, exerciseId: String, _ model: WorkoutModel) async {
        if let id = await model.addPlanned(slot, exerciseId: exerciseId) {
            await openLogSheet(model, id)
        }
    }

    private func openLogSheet(_ model: WorkoutModel, _ exerciseId: UUID) async {
        let entry = await model.prefill(for: exerciseId)
        setSheet = SetSheetRequest(workoutExerciseId: exerciseId, setId: nil, entry: entry)
    }
}

/// An exercise with its sets; shared by the active workout and History.
struct ExerciseSetsSection: View {
    let model: WorkoutModel
    let exercise: WorkoutExercise
    let onTapSet: (WorkoutSet) -> Void
    var onLog: (() -> Void)?
    var onRemove: (() -> Void)?
    /// History review: change the exercise label and each set's label status.
    var onChangeExercise: (() -> Void)?
    var onLabelStatus: ((WorkoutSet, LabelStatus) -> Void)?

    var body: some View {
        Section {
            ForEach(exercise.sets) { set in
                Button { onTapSet(set) } label: { SetRow(set: set) }
                    .tint(DSColor.primaryText)
                    .contextMenu {
                        if let onLabelStatus {
                            ForEach(LabelStatus.allCases) { status in
                                Button {
                                    onLabelStatus(set, status)
                                } label: {
                                    if set.labelStatus == status {
                                        Label(status.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(status.displayName)
                                    }
                                }
                            }
                        }
                    }
                    .swipeActions(edge: .leading) {
                        if let onLabelStatus {
                            Button(set.labelStatus == .uncertain ? "Confirm" : "Unsure") {
                                onLabelStatus(set, set.labelStatus == .uncertain ? .confirmed : .uncertain)
                            }
                            .tint(DSColor.warning)
                        }
                    }
            }
            if let onLog {
                Button("Log set", systemImage: "plus.circle.fill", action: onLog)
                    .font(DSFont.body.weight(.semibold))
            }
        } header: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name(exercise.performedExerciseId))
                        .font(DSFont.sectionTitle)
                        .foregroundStyle(DSColor.primaryText)
                        .textCase(nil)
                    if exercise.provenance == .substituted, let planned = exercise.plannedExerciseId {
                        Text("Instead of \(model.name(planned))")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.secondaryText)
                            .textCase(nil)
                    }
                }
                Spacer()
                if let onChangeExercise {
                    Button("Change exercise", systemImage: "arrow.triangle.2.circlepath", action: onChangeExercise)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(DSColor.accent)
                }
                if let onRemove, exercise.sets.isEmpty {
                    Button("Remove", systemImage: "xmark.circle", action: onRemove)
                        .labelStyle(.iconOnly)
                        .foregroundStyle(DSColor.secondaryText)
                }
            }
        }
    }
}

extension WorkoutModel {
    /// Returns and clears the last error, for showing inside a sheet.
    func takeError() -> String {
        defer { errorMessage = nil }
        return errorMessage ?? "Unknown error."
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
