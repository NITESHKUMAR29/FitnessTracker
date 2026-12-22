import SwiftUI
import DesignSystem
import DomainModels

/// Confirm a set: reps and weight on the Digital Crown, then Log.
struct WatchSetEntryView: View {
    let initial: SetEntry
    @Environment(WatchWorkoutController.self) private var controller
    @Environment(\.dismiss) private var dismiss
    @State private var entry = SetEntry()
    @State private var reps = 10.0
    @State private var weight = 0.0
    @State private var usesWeight = false
    @FocusState private var focus: Field?

    enum Field { case reps, weight }

    var body: some View {
        ScrollView {
            VStack(spacing: DSSpacing.s) {
                if initial.durationSeconds != nil {
                    Text(WatchFormat.clock(TimeInterval(entry.durationSeconds ?? 0)))
                        .font(DSFont.displayValue.monospacedDigit())
                } else {
                    valueRow(label: "Reps", value: "\(Int(reps))", field: .reps, tag: entry.repCountSource)
                        .digitalCrownRotation($reps, from: 0, through: 100, by: 1, sensitivity: .medium)
                }
                if usesWeight {
                    valueRow(label: entry.load?.unit.displayName ?? "kg", value: weight.formatted(.number.precision(.fractionLength(0...1))),
                             field: .weight, tag: entry.load?.provenance)
                        .digitalCrownRotation($weight, from: 0, through: 500, by: 2.5, sensitivity: .low)
                } else {
                    Button("Add weight") {
                        usesWeight = true
                        focus = .weight
                    }
                    .font(DSFont.caption)
                }
                Picker("Side", selection: $entry.side) {
                    ForEach(SetSide.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Warm-up", isOn: $entry.isWarmup)
                Button("Log set") { log() }
                    .buttonStyle(.dsPrimary)
            }
        }
        .onAppear {
            entry = initial
            reps = Double(initial.repCount ?? 10)
            weight = initial.load?.value ?? 0
            usesWeight = initial.load != nil
            focus = .reps
        }
    }

    private func valueRow(label: String, value: String, field: Field, tag: ValueProvenance?) -> some View {
        VStack(spacing: 0) {
            Text(value)
                .font(DSFont.displayValue.monospacedDigit())
                .foregroundStyle(focus == field ? DSColor.accent : DSColor.primaryText)
            Text(tag.flatMap { $0 == .userConfirmed ? nil : "\(label) · \($0.displayName)" } ?? label)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .focusable()
        .focused($focus, equals: field)
        .accessibilityElement(children: .combine)
    }

    private func log() {
        var result = entry
        if initial.durationSeconds == nil {
            result.repCount = Int(reps)
        }
        if usesWeight {
            let base = entry.load ?? SetLoad(value: 0, unit: controller.weightUnit, semantics: .totalExternal)
            result.load = SetLoad(value: weight, unit: base.unit, semantics: base.semantics)
        } else {
            result.load = nil
        }
        if controller.logSet(result) { dismiss() }
    }
}
