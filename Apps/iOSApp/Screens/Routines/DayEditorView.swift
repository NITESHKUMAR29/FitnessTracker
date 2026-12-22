import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// One training day: exercise order, supersets and targets.
struct DayEditorView: View {
    @Bindable var editor: RoutineEditor
    let dayId: String

    @AppStorage(PreferenceKey.defaultRestSeconds) private var defaultRest = RestDuration.default
    @State private var isPicking = false
    /// DEBUG `-uiOpenSlot <index>` deep link.
    @State private var debugSlot: SlotRoute?

    var body: some View {
        Group {
            if let routine = editor.routine, let day = editor.day(dayId) {
                content(routine: routine, day: day)
            } else {
                EmptyStateView(systemImage: "questionmark.circle", title: "Day not found", message: "It may have been deleted.")
            }
        }
        .background(DSColor.background)
        .navigationTitle(editor.day(dayId)?.name ?? "Day")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: SlotRoute.self) { route in
            SlotEditorView(editor: editor, dayId: route.dayId, slotId: route.slotId)
        }
        .navigationDestination(item: $debugSlot) { route in
            SlotEditorView(editor: editor, dayId: route.dayId, slotId: route.slotId)
        }
        .task {
            if let index = DebugLaunch.openSlotIndex, let day = editor.day(dayId), day.slots.indices.contains(index) {
                debugSlot = SlotRoute(dayId: dayId, slotId: day.slots[index].id)
            }
        }
        .sheet(isPresented: $isPicking) {
            ExercisePickerView(title: "Add exercise") { exercise in
                editor.addExercise(exercise, to: dayId, defaultRestSeconds: defaultRest)
            }
        }
    }

    private func content(routine: Routine, day: RoutineDay) -> some View {
        let labels = day.supersetLabels
        return List {
            Section {
                CommitTextField("Day name", value: day.name) { name in
                    editor.updateDay(dayId) { $0.name = name }
                }
                if routine.schedule == .weekly {
                    Picker("Weekday", selection: Binding(
                        get: { day.weekday ?? 2 },
                        set: { value in editor.updateDay(dayId) { $0.weekday = value } }
                    )) {
                        ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { weekday in
                            let taken = routine.days.contains { $0.id != dayId && $0.weekday == weekday }
                            Text(Calendar.current.weekdayName(weekday) + (taken ? " (used)" : "")).tag(weekday)
                        }
                    }
                }
            }

            Section {
                ForEach(Array(day.slots.enumerated()), id: \.element.id) { index, slot in
                    NavigationLink(value: SlotRoute(dayId: dayId, slotId: slot.id)) {
                        SlotRow(slot: slot, name: editor.name(of: slot.exerciseId), supersetLabel: labels[slot.id])
                    }
                    .contextMenu { supersetActions(slot: slot, index: index) }
                    .swipeActions(edge: .leading) { supersetActions(slot: slot, index: index) }
                }
                .onMove { source, destination in editor.updateDay(dayId) { $0.moveSlots(fromOffsets: source, toOffset: destination) } }
                .onDelete { offsets in editor.updateDay(dayId) { $0.removeSlots(atOffsets: offsets) } }

                Button("Add exercise", systemImage: "plus") { isPicking = true }
            } header: {
                HStack {
                    Text("Exercises")
                    Spacer()
                    if !day.slots.isEmpty { EditButton().font(DSFont.caption) }
                }
            } footer: {
                Text("Swipe right on an exercise to superset it with the one above. Swipe left to delete.")
            }

            if !labels.isEmpty {
                Section {
                    Picker("Rest in supersets", selection: Binding(
                        get: { day.supersetRest },
                        set: { value in editor.updateDay(dayId) { $0.supersetRest = value } }
                    )) {
                        ForEach(SupersetRestPolicy.allCases) { Text($0.displayName).tag($0) }
                    }
                } footer: {
                    Text(day.supersetRest == .afterRound
                         ? "No rest between exercises of a superset; rest after the last one."
                         : "Rest after every exercise, using each exercise's rest time.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func supersetActions(slot: RoutineSlot, index: Int) -> some View {
        if slot.supersetGroupId != nil {
            Button("Remove from superset", systemImage: "xmark") {
                editor.updateDay(dayId) { $0.unlink(slotId: slot.id) }
            }
            .tint(DSColor.secondaryText)
        } else if index > 0 {
            Button("Superset with previous", systemImage: "link") {
                editor.updateDay(dayId) { $0.linkWithPrevious(slotId: slot.id) }
            }
            .tint(DSColor.accent)
        }
    }
}

struct SlotRoute: Hashable, Identifiable {
    var id: String { slotId }
    let dayId: String
    let slotId: String
}

private struct SlotRow: View {
    let slot: RoutineSlot
    let name: String
    let supersetLabel: String?

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            if let supersetLabel {
                Text(supersetLabel)
                    .font(DSFont.caption.weight(.semibold))
                    .foregroundStyle(DSColor.accent)
                    .frame(width: 24, height: 24)
                    .background(DSColor.accentSubtle, in: Circle())
                    .accessibilityLabel("Superset \(supersetLabel)")
            }
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text(name)
                    .font(DSFont.body)
                    .foregroundStyle(DSColor.primaryText)
                Text(SlotSummary.text(slot))
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.secondaryText)
            }
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

enum SlotSummary {
    /// "3 × 8–12 · Planned 60 kg · Rest 2m 30s · 2 alternatives"
    static func text(_ slot: RoutineSlot) -> String {
        var parts: [String] = []
        if let range = slot.repRange {
            parts.append("\(slot.targetSets) × \(range.displayText)" + (slot.repCountMeaning == .perSide ? " /side" : ""))
        } else if let duration = slot.targetDurationSeconds {
            parts.append("\(slot.targetSets) × \(Duration.restText(duration))")
        } else {
            parts.append(slot.targetSets == 1 ? "1 set" : "\(slot.targetSets) sets")
        }
        if let load = slot.targetLoad { parts.append("Planned \(load.displayText)") }
        if let rest = slot.restSeconds { parts.append("Rest \(Duration.restText(rest))") }
        if !slot.alternatives.isEmpty {
            parts.append(slot.alternatives.count == 1 ? "1 alternative" : "\(slot.alternatives.count) alternatives")
        }
        return parts.joined(separator: " · ")
    }
}
