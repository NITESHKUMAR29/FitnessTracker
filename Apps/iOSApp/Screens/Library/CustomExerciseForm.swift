import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// Create or edit a private custom exercise (PRD §5.1, §5.4).
struct CustomExerciseForm: View {
    /// Nil to create a new exercise.
    let editing: Exercise?

    @Environment(\.exerciseRepository) private var repository
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CustomExerciseDraft
    @State private var aliasText: String
    @State private var hasRestDefault: Bool
    @State private var issues: [CustomExerciseDraft.Issue] = []
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(editing: Exercise?, initialName: String = "") {
        self.editing = editing
        let draft = editing.map(CustomExerciseDraft.init) ?? CustomExerciseDraft(name: initialName)
        _draft = State(initialValue: draft)
        _aliasText = State(initialValue: draft.aliases.joined(separator: ", "))
        _hasRestDefault = State(initialValue: draft.defaultRestSeconds != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                if !issues.isEmpty {
                    Section {
                        ForEach(issues, id: \.self) { issue in
                            Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(DSColor.danger)
                                .font(DSFont.body)
                        }
                    }
                }

                Section {
                    TextField("Name", text: $draft.name)
                        .textInputAutocapitalization(.words)
                    TextField("Other names, separated by commas", text: $aliasText, axis: .vertical)
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("Name")
                } footer: {
                    Text("Other names help search, e.g. “LM press” for Landmine Press.")
                }

                Section("Required") {
                    Picker("Type", selection: $draft.modality) {
                        ForEach(Modality.allCases) { Text($0.displayName).tag($0) }
                    }
                    MultiSelectLink(title: "Equipment", selection: $draft.equipment)
                    MultiSelectLink(title: "Movement", selection: $draft.movementPattern)
                    Picker("Track by", selection: $draft.trackingMode) {
                        ForEach(TrackingMode.allCases) { Text($0.displayName).tag($0) }
                    }
                }

                Section("Muscles") {
                    MultiSelectLink(title: "Primary", selection: $draft.primaryMuscles)
                    MultiSelectLink(title: "Secondary", selection: $draft.secondaryMuscles)
                }

                Section("Logging") {
                    Picker("Weight means", selection: $draft.loadSemantics) {
                        ForEach(LoadSemantics.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Sides", selection: $draft.laterality) {
                        ForEach(Laterality.allCases) { Text($0.displayName).tag($0) }
                    }
                    Toggle("Default rest", isOn: $hasRestDefault.animation())
                    if hasRestDefault {
                        Stepper(value: restBinding, in: RestDuration.range, step: 15) {
                            Text(Duration.seconds(restBinding.wrappedValue).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated)))
                        }
                    }
                }

                Section {
                    Picker("Wrist tracking", selection: $draft.wristObservability) {
                        ForEach(WristObservability.allCases) { Text($0.detailName).tag($0) }
                    }
                } header: {
                    Text("Watch")
                } footer: {
                    Text("How much your wrist moves during this exercise. Leave “Not reliably observable” if unsure: it is then always logged manually.")
                }

                Section("How to (optional)") {
                    TextField("Cues or setup notes", text: $draft.instructions, axis: .vertical)
                        .lineLimit(3...8)
                }
            }
            .navigationTitle(editing == nil ? "New exercise" : "Edit exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(draft.trimmedName.isEmpty || isSaving)
                }
            }
            .alert("Couldn't save", isPresented: .constant(errorMessage != nil), presenting: errorMessage) { _ in
                Button("OK") { errorMessage = nil }
            } message: { Text($0) }
        }
        .interactiveDismissDisabled(isDirty)
    }

    private var restBinding: Binding<Int> {
        Binding(
            get: { draft.defaultRestSeconds ?? RestDuration.default },
            set: { draft.defaultRestSeconds = $0 }
        )
    }

    private var isDirty: Bool {
        let original = editing.map(CustomExerciseDraft.init) ?? CustomExerciseDraft()
        return preparedDraft != original && !draft.trimmedName.isEmpty
    }

    /// Draft with the alias text and rest toggle applied.
    private var preparedDraft: CustomExerciseDraft {
        var result = draft
        result.aliases = aliasText.split(separator: ",").map(String.init)
        result.defaultRestSeconds = hasRestDefault ? (draft.defaultRestSeconds ?? RestDuration.default) : nil
        return result
    }

    private func save() async {
        guard let repository else { return }
        isSaving = true
        defer { isSaving = false }
        let prepared = preparedDraft
        do {
            issues = try await repository.issues(for: prepared, editingId: editing?.id)
            guard issues.isEmpty else { return }
            if let editing {
                try await repository.updateCustom(id: editing.id, with: prepared)
            } else {
                try await repository.createCustom(prepared)
            }
            dismiss()
        } catch ExerciseCatalogError.invalid(let found) {
            issues = found
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Row that opens a checklist for a multi-value vocabulary field.
private struct MultiSelectLink<Value: ExerciseVocabulary>: View {
    let title: String
    @Binding var selection: Set<Value>

    var body: some View {
        NavigationLink {
            List(Value.allCases) { value in
                Button {
                    if selection.contains(value) { selection.remove(value) } else { selection.insert(value) }
                } label: {
                    HStack {
                        Text(value.displayName)
                            .foregroundStyle(DSColor.primaryText)
                        Spacer()
                        if selection.contains(value) {
                            Image(systemName: "checkmark")
                                .foregroundStyle(DSColor.accent)
                                .accessibilityLabel("Selected")
                        }
                    }
                }
                .accessibilityAddTraits(selection.contains(value) ? .isSelected : [])
            }
            .navigationTitle(title)
        } label: {
            LabeledContent(title) {
                Text(summary)
                    .lineLimit(1)
                    .foregroundStyle(selection.isEmpty ? DSColor.secondaryText : DSColor.primaryText)
            }
        }
    }

    private var summary: String {
        switch selection.count {
        case 0: "None"
        case 1, 2: selection.map(\.displayName).sorted().joined(separator: ", ")
        default: "\(selection.count) selected"
        }
    }
}

#Preview {
    CustomExerciseForm(editing: nil)
        .environment(\.exerciseRepository, PreviewData.repository)
        .tint(DSColor.accent)
}
