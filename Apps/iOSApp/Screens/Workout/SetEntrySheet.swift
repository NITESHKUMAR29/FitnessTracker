import SwiftUI
import DesignSystem
import DomainModels

/// Log or edit one set. Prefilled values show where they came from until the user logs them.
struct SetEntrySheet: View {
    let title: String
    let exercise: Exercise?
    let initial: SetEntry
    let saveTitle: String
    /// Returns an error message to show, or nil when saved.
    let onSave: (SetEntry) -> String?
    var onDelete: (() -> Void)?

    @AppStorage(PreferenceKey.weightUnit) private var preferredUnit = WeightUnit.kg
    @Environment(\.dismiss) private var dismiss
    @State private var entry = SetEntry()
    @State private var weightText = ""
    @State private var usesWeight = false
    @State private var error: String?
    @State private var confirmDelete = false

    private var tracksTime: Bool {
        initial.durationSeconds != nil || [.hold, .duration, .interval].contains(exercise?.trackingMode)
    }

    var body: some View {
        NavigationStack {
            Form {
                if tracksTime {
                    Section {
                        Stepper(value: durationBinding, in: 5...3600, step: 5) {
                            HStack {
                                Text("Time")
                                Spacer()
                                Text(Duration.restText(entry.durationSeconds ?? 0)).monospacedDigit()
                            }
                        }
                    }
                } else {
                    Section {
                        Stepper(value: repsBinding, in: SetEntry.validReps) {
                            HStack {
                                Text("Reps")
                                ProvenanceTag(provenance: entry.repCountSource)
                                Spacer()
                                Text(entry.repCount.map(String.init) ?? "—")
                                    .font(DSFont.sectionTitle.monospacedDigit())
                            }
                        }
                        if let meaning = entry.repCountMeaning {
                            LabeledContent("Counted as", value: meaning.displayName)
                        }
                    }
                }

                Section("Weight") {
                    Toggle("Uses weight", isOn: $usesWeight.animation())
                        .onChange(of: usesWeight) { if usesWeight && entry.load == nil { entry.load = emptyLoad } }
                    if usesWeight {
                        HStack {
                            TextField("0", text: $weightText)
                                .keyboardType(.decimalPad)
                                .font(DSFont.sectionTitle.monospacedDigit())
                                .onChange(of: weightText) { entry.load?.provenance = .userConfirmed }
                            ProvenanceTag(provenance: entry.load?.provenance)
                            Picker("Unit", selection: unitBinding) {
                                ForEach(WeightUnit.allCases) { Text($0.displayName).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 110)
                        }
                        HStack(spacing: DSSpacing.s) {
                            ForEach([-2.5, 2.5, 5], id: \.self) { step in
                                Button(step > 0 ? "+\(step.formatted())" : step.formatted()) { adjustWeight(by: step) }
                                    .buttonStyle(.bordered)
                            }
                        }
                        Picker("Weight means", selection: semanticsBinding) {
                            ForEach(LoadSemantics.allCases) { Text($0.displayName).tag($0) }
                        }
                    }
                }

                Section {
                    Picker("Side", selection: $entry.side) {
                        ForEach(SetSide.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Result", selection: $entry.completion) {
                        ForEach(SetCompletion.allCases) { Text($0.displayName).tag($0) }
                    }
                    Toggle("Warm-up set", isOn: $entry.isWarmup)
                }

                Section("Notes") {
                    TextField("Optional", text: notesBinding, axis: .vertical)
                        .lineLimit(1...4)
                }

                if let onDelete {
                    Section {
                        Button("Delete set", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("Delete this set?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Delete set", role: .destructive) {
                                    onDelete()
                                    dismiss()
                                }
                            }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saveTitle) { save() }.fontWeight(.semibold)
                }
            }
            .alert("Can't save this set", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
            .onAppear(perform: setUp)
        }
    }

    private func setUp() {
        entry = initial
        if tracksTime, entry.durationSeconds == nil { entry.durationSeconds = 30 }
        usesWeight = initial.load != nil
            || (exercise.map { ![.none, .bodyweight].contains($0.loadSemantics) } ?? false)
        if entry.load == nil, usesWeight {
            entry.load = emptyLoad
            weightText = ""
        } else {
            weightText = entry.load.map { $0.value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) } ?? ""
        }
    }

    private func save() {
        var result = entry
        if tracksTime { result.repCount = nil; result.repCountSource = nil } else { result.durationSeconds = nil }
        if usesWeight {
            let text = weightText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
            guard let value = Double(text), value >= 0 else {
                error = "Enter the weight as a number, or turn off \"Uses weight\"."
                return
            }
            result.load?.value = value
        } else {
            result.load = nil
        }
        if let message = onSave(result) {
            error = message
        } else {
            dismiss()
        }
    }

    /// Blank weight in the preferred unit; weight is never guessed.
    private var emptyLoad: SetLoad {
        let semantics = exercise?.loadSemantics ?? .totalExternal
        return SetLoad(value: 0, unit: preferredUnit, semantics: semantics == .none ? .totalExternal : semantics)
    }

    private func adjustWeight(by step: Double) {
        let current = Double(weightText.replacingOccurrences(of: ",", with: ".")) ?? 0
        let next = max(0, current + step)
        weightText = next.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }

    private var repsBinding: Binding<Int> {
        Binding(get: { entry.repCount ?? 0 }, set: { entry.repCount = $0; entry.repCountSource = .userConfirmed })
    }

    private var durationBinding: Binding<Int> {
        Binding(get: { entry.durationSeconds ?? 30 }, set: { entry.durationSeconds = $0 })
    }

    private var unitBinding: Binding<WeightUnit> {
        Binding(get: { entry.load?.unit ?? preferredUnit }, set: { entry.load?.unit = $0 })
    }

    private var semanticsBinding: Binding<LoadSemantics> {
        Binding(get: { entry.load?.semantics ?? .totalExternal }, set: { entry.load?.semantics = $0 })
    }

    private var notesBinding: Binding<String> {
        Binding(get: { entry.notes ?? "" }, set: { entry.notes = $0.isEmpty ? nil : $0 })
    }
}
