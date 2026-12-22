import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// One exercise slot: targets, rest, sides, tempo, alternatives (PRD §6.1, §6.2).
struct SlotEditorView: View {
    @Bindable var editor: RoutineEditor
    let dayId: String
    let slotId: String

    @AppStorage(PreferenceKey.weightUnit) private var weightUnit = WeightUnit.kg
    @AppStorage(PreferenceKey.defaultRestSeconds) private var defaultRest = RestDuration.default
    @Environment(\.dismiss) private var dismiss
    @State private var picker: PickerPurpose?
    @State private var substitutes: [ExerciseListItem] = []

    private enum PickerPurpose: String, Identifiable {
        case replace, alternative
        var id: String { rawValue }
    }

    private enum TargetKind: String, CaseIterable, Identifiable {
        case reps, time, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .reps: "Reps"
            case .time: "Time"
            case .none: "Sets only"
            }
        }
    }

    var body: some View {
        Group {
            if let day = editor.day(dayId), let index = day.slots.firstIndex(where: { $0.id == slotId }) {
                form(day: day, slot: day.slots[index], index: index)
            } else {
                EmptyStateView(systemImage: "questionmark.circle", title: "Exercise removed", message: "It is no longer in this day.")
            }
        }
        .background(DSColor.background)
        .navigationTitle(editor.day(dayId)?.slots.first { $0.id == slotId }.map { editor.name(of: $0.exerciseId) } ?? "Exercise")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $picker) { purpose in
            pickerSheet(purpose)
        }
        .task(id: editor.day(dayId)?.slots.first { $0.id == slotId }?.exerciseId) {
            guard let exerciseId = editor.day(dayId)?.slots.first(where: { $0.id == slotId })?.exerciseId else { return }
            substitutes = await editor.substitutes(for: exerciseId)
        }
    }

    // MARK: Form

    private func form(day: RoutineDay, slot: RoutineSlot, index: Int) -> some View {
        let exercise = editor.exercises[slot.exerciseId]
        return List {
            Section {
                LabeledContent("Exercise", value: editor.name(of: slot.exerciseId))
                if let exercise {
                    LabeledContent("Tracked by", value: exercise.trackingMode.displayName)
                }
                Button("Change exercise", systemImage: "arrow.triangle.2.circlepath") { picker = .replace }
            } footer: {
                if exercise?.isActive == false {
                    Label("This exercise was deleted from the library. Pick another one.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DSColor.warning)
                }
            }

            targetsSection(slot)
            loadSection(slot, exercise: exercise)

            Section("Rest") {
                Toggle("Rest timer", isOn: Binding(
                    get: { slot.restSeconds != nil },
                    set: { on in update { $0.restSeconds = on ? (exercise?.defaultRestSeconds ?? defaultRest) : nil } }
                ))
                if let rest = slot.restSeconds {
                    Stepper(value: Binding(get: { rest }, set: { value in update { $0.restSeconds = value } }), in: RestDuration.range, step: 15) {
                        LabeledContent("Rest", value: Duration.restText(rest))
                    }
                }
            }

            sidesSection(slot)

            Section {
                OptionalTextField("Tempo, e.g. 3-1-1", value: slot.tempo, maxLength: RoutineSlot.maxTempoLength) { value in
                    update { $0.tempo = value }
                }
                OptionalTextField("Notes", value: slot.notes) { value in update { $0.notes = value } }
            } header: {
                Text("Tempo and notes")
            } footer: {
                Text("Tempo is lowering – pause – lifting, in seconds.")
            }

            alternativesSection(slot)

            if index > 0 || slot.supersetGroupId != nil {
                Section {
                    Toggle("Superset with previous exercise", isOn: Binding(
                        get: { slot.supersetGroupId != nil && index > 0 && day.slots[index - 1].supersetGroupId == slot.supersetGroupId },
                        set: { on in
                            editor.updateDay(dayId) { day in
                                if on { day.linkWithPrevious(slotId: slotId) } else { day.unlink(slotId: slotId) }
                            }
                        }
                    ))
                    .disabled(index == 0)
                }
            }

            Section {
                Button("Remove from day", systemImage: "trash", role: .destructive) {
                    editor.updateDay(dayId) { day in
                        if let position = day.slots.firstIndex(where: { $0.id == slotId }) { day.removeSlots(atOffsets: [position]) }
                    }
                    dismiss()
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func targetsSection(_ slot: RoutineSlot) -> some View {
        let kind: TargetKind = slot.repRange != nil ? .reps : (slot.targetDurationSeconds != nil ? .time : .none)
        return Section("Target") {
            Stepper(value: Binding(get: { slot.targetSets }, set: { value in update { $0.targetSets = value } }), in: RoutineSlot.validSets) {
                LabeledContent("Sets", value: "\(slot.targetSets)")
            }
            Picker("Per set", selection: Binding(get: { kind }, set: { newKind in
                update { slot in
                    switch newKind {
                    case .reps:
                        slot.repRange = slot.repRange ?? RepRange(min: 8, max: 12)
                        slot.targetDurationSeconds = nil
                    case .time:
                        slot.targetDurationSeconds = slot.targetDurationSeconds ?? 60
                        slot.repRange = nil
                    case .none:
                        slot.repRange = nil
                        slot.targetDurationSeconds = nil
                    }
                }
            })) {
                ForEach(TargetKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            if let range = slot.repRange {
                Stepper(value: Binding(get: { range.min }, set: { value in update { $0.repRange?.min = value } }), in: RepRange.validReps.lowerBound...range.max) {
                    LabeledContent("Min reps", value: "\(range.min)")
                }
                Stepper(value: Binding(get: { range.max }, set: { value in update { $0.repRange?.max = value } }), in: range.min...RepRange.validReps.upperBound) {
                    LabeledContent("Max reps", value: "\(range.max)")
                }
            }
            if let duration = slot.targetDurationSeconds {
                Stepper(value: Binding(get: { duration }, set: { value in update { $0.targetDurationSeconds = value } }),
                        in: RoutineSlot.validDuration, step: duration < 120 ? 5 : 30) {
                    LabeledContent("Time", value: Duration.restText(duration))
                }
            }
        }
    }

    private func loadSection(_ slot: RoutineSlot, exercise: Exercise?) -> some View {
        Section {
            Toggle("Planned weight", isOn: Binding(
                get: { slot.targetLoad != nil },
                set: { on in
                    update { $0.targetLoad = on ? TargetLoad(value: 0, unit: weightUnit, semantics: exercise?.loadSemantics ?? .totalExternal) : nil }
                }
            ))
            if let load = slot.targetLoad {
                HStack {
                    TextField("Weight", value: Binding(
                        get: { load.value },
                        set: { value in update { $0.targetLoad?.value = value } }
                    ), format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    Picker("Unit", selection: Binding(get: { load.unit }, set: { value in update { $0.targetLoad?.unit = value } })) {
                        ForEach(WeightUnit.allCases) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Picker("Weight means", selection: Binding(get: { load.semantics }, set: { value in update { $0.targetLoad?.semantics = value } })) {
                    ForEach(LoadSemantics.allCases) { Text($0.displayName).tag($0) }
                }
            }
        } header: {
            Text("Weight")
        } footer: {
            Text("Shown as “Planned” during a workout until you confirm what you actually lifted.")
        }
    }

    @ViewBuilder
    private func sidesSection(_ slot: RoutineSlot) -> some View {
        Section {
            Picker("Sides", selection: Binding(get: { slot.laterality }, set: { value in
                update {
                    $0.laterality = value
                    $0.repCountMeaning = RepCountMeaning.default(for: value)
                }
            })) {
                ForEach(Laterality.allCases) { Text($0.displayName).tag($0) }
            }
            if slot.laterality == .unilateral || slot.laterality == .alternating {
                Picker("Rep count means", selection: Binding(
                    get: { slot.repCountMeaning ?? .perSide },
                    set: { value in update { $0.repCountMeaning = value } }
                )) {
                    ForEach(RepCountMeaning.allCases) { Text($0.displayName).tag($0) }
                }
            }
        } header: {
            Text("Sides")
        } footer: {
            if slot.laterality == .unilateral || slot.laterality == .alternating {
                Text("10 left + 10 right can mean 10 per side, 20 total, or 10 pairs. FitTrack never converts between them.")
            }
        }
    }

    private func alternativesSection(_ slot: RoutineSlot) -> some View {
        Section {
            ForEach(slot.alternatives, id: \.self) { id in
                Text(editor.name(of: id))
                    .font(DSFont.body)
                    .foregroundStyle(DSColor.primaryText)
                    .swipeActions {
                        Button("Make main", systemImage: "arrow.up") {
                            update { slot in
                                let main = slot.exerciseId
                                slot.exerciseId = id
                                slot.alternatives = [main] + slot.alternatives.filter { $0 != id }
                            }
                        }
                        .tint(DSColor.accent)
                    }
            }
            .onDelete { offsets in update { $0.alternatives.removeElements(atOffsets: offsets) } }
            .onMove { source, destination in update { $0.alternatives.moveElements(fromOffsets: source, toOffset: destination) } }
            Button("Add alternative", systemImage: "plus") { picker = .alternative }
        } header: {
            Text("Alternatives")
        } footer: {
            Text("Substitutes you might do instead, e.g. when the equipment is taken. Swipe to remove or make one the main exercise.")
        }
    }

    // MARK: Pickers

    private func pickerSheet(_ purpose: PickerPurpose) -> some View {
        let slot = editor.day(dayId)?.slots.first { $0.id == slotId }
        let used = Set(slot?.candidateExerciseIds ?? [])
        return ExercisePickerView(
            title: purpose == .replace ? "Change exercise" : "Add alternative",
            suggested: substitutes,
            excluding: used
        ) { exercise in
            editor.rememberExercise(exercise)
            update { slot in
                switch purpose {
                case .alternative:
                    slot.alternatives.append(exercise.id)
                case .replace:
                    // Keep targets; take the new exercise's sides and default rest.
                    slot.alternatives.removeAll { $0 == exercise.id }
                    slot.exerciseId = exercise.id
                    slot.laterality = exercise.laterality
                    slot.repCountMeaning = RepCountMeaning.default(for: exercise.laterality)
                    if slot.targetLoad != nil { slot.targetLoad?.semantics = exercise.loadSemantics }
                }
            }
        }
    }

    private func update(_ change: @escaping (inout RoutineSlot) -> Void) {
        editor.updateSlot(dayId: dayId, slotId: slotId, change)
    }
}

/// Text field for an optional value: empty saves nil. Commits on submit, focus loss or disappear.
struct OptionalTextField: View {
    let title: String
    let value: String?
    var maxLength: Int?
    let commit: (String?) -> Void

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(_ title: String, value: String?, maxLength: Int? = nil, commit: @escaping (String?) -> Void) {
        self.title = title
        self.value = value
        self.maxLength = maxLength
        self.commit = commit
        _text = State(initialValue: value ?? "")
    }

    var body: some View {
        TextField(title, text: $text, axis: .vertical)
            .focused($isFocused)
            .onChange(of: text) { _, newValue in
                if let maxLength, newValue.count > maxLength { text = String(newValue.prefix(maxLength)) }
            }
            .onChange(of: isFocused) { _, focused in if !focused { save() } }
            .onChange(of: value) { _, newValue in if !isFocused { text = newValue ?? "" } }
            .onDisappear(perform: save)
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let newValue = trimmed.isEmpty ? nil : trimmed
        if newValue != value { commit(newValue) }
    }
}
