import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// Routine builder, routine level (PRD §4.5): name, split, schedule, active, days.
struct RoutineDetailView: View {
    let routineId: String
    var openDayId: String?

    @Environment(\.routineRepository) private var routines
    @Environment(\.exerciseRepository) private var catalog
    @State private var editor: RoutineEditor?

    var body: some View {
        Group {
            if let editor {
                RoutineDetailContent(editor: editor, openDayId: openDayId)
            } else {
                ProgressView()
            }
        }
        .background(DSColor.background)
        .task {
            guard editor == nil, let routines, let catalog else { return }
            let editor = RoutineEditor(routineId: routineId, routines: routines, catalog: catalog)
            self.editor = editor
            await editor.observe()
        }
    }
}

private struct RoutineDetailContent: View {
    @Bindable var editor: RoutineEditor
    /// Day opened programmatically (debug deep link).
    @State private var pendingDay: DayRoute?

    init(editor: RoutineEditor, openDayId: String?) {
        self.editor = editor
        _pendingDay = State(initialValue: openDayId.map(DayRoute.init))
    }

    var body: some View {
        Group {
            if let routine = editor.routine {
                form(routine)
            } else if editor.hasLoaded {
                EmptyStateView(systemImage: "questionmark.circle", title: "Routine not found", message: "It may have been deleted.")
            } else {
                ProgressView()
            }
        }
        .navigationTitle(editor.routine?.name ?? "Routine")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: DayRoute.self) { route in
            DayEditorView(editor: editor, dayId: route.dayId)
        }
        .navigationDestination(item: $pendingDay) { route in
            DayEditorView(editor: editor, dayId: route.dayId)
        }
        .alert("Couldn't save", isPresented: .constant(editor.errorMessage != nil), presenting: editor.errorMessage) { _ in
            Button("OK") { editor.errorMessage = nil }
        } message: { Text($0) }
    }

    private func form(_ routine: Routine) -> some View {
        List {
            Section {
                CommitTextField("Routine name", value: routine.name) { name in
                    editor.update { $0.name = name }
                }
                .font(DSFont.body)
                Picker("Split", selection: Binding(get: { routine.splitType }, set: { value in editor.update { $0.splitType = value } })) {
                    ForEach(SplitType.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Schedule", selection: Binding(get: { routine.schedule }, set: { value in editor.update { Self.setSchedule(value, on: &$0) } })) {
                    ForEach(RoutineSchedule.allCases) { Text($0.displayName).tag($0) }
                }
            } footer: {
                Text(routine.schedule == .rotation
                     ? "Days follow each other in order, whatever the weekday. Skipping or repeating a day is always fine."
                     : "Each day is pinned to a weekday. Other weekdays are rest days.")
            }

            Section {
                Toggle(isOn: Binding(get: { routine.isActive }, set: { value in Task { await editor.setActive(value) } })) {
                    Label("Active routine", systemImage: "checkmark.circle")
                }
                .disabled(routine.isArchived || routine.days.isEmpty)
                if routine.isActive, routine.schedule == .rotation, routine.days.count > 1 {
                    Picker("Next day", selection: Binding(
                        get: { routine.plannedDay(on: Date())?.id ?? "" },
                        set: { id in Task { await editor.setNextDay(id) } }
                    )) {
                        ForEach(routine.days) { Text($0.name).tag($0.id) }
                    }
                }
            } footer: {
                if routine.isArchived {
                    Text("Archived routines can't be active. Unarchive it from the Routines list.")
                } else {
                    Text("The active routine suggests what's next. It never forces an exercise: free workouts and changes are always allowed.")
                }
            }

            Section {
                ForEach(routine.days) { day in
                    NavigationLink(value: DayRoute(dayId: day.id)) {
                        DayRow(day: day, schedule: routine.schedule, isNext: routine.isActive && routine.plannedDay(on: Date())?.id == day.id, editor: editor)
                    }
                }
                .onMove { source, destination in editor.update { $0.moveDays(fromOffsets: source, toOffset: destination) } }
                .onDelete { offsets in editor.update { $0.removeDays(atOffsets: offsets) } }

                Button("Add day", systemImage: "plus") {
                    editor.update { routine in
                        let used = Set(routine.days.compactMap(\.weekday))
                        let weekday = routine.schedule == .weekly ? (2...7).first { !used.contains($0) } ?? (1...7).first { !used.contains($0) } : nil
                        routine.days.append(RoutineDay(name: "Day \(routine.days.count + 1)", weekday: weekday))
                    }
                }
                .disabled(routine.schedule == .weekly && routine.days.count >= 7)
            } header: {
                HStack {
                    Text("Days")
                    Spacer()
                    EditButton().font(DSFont.caption)
                }
            } footer: {
                Text("Swipe to delete a day. Use Edit to reorder.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    /// Switching to weekly pins unpinned days to free weekdays (Mon first) so the routine stays valid.
    static func setSchedule(_ schedule: RoutineSchedule, on routine: inout Routine) {
        routine.schedule = schedule
        guard schedule == .weekly else { return }
        var used: Set<Int> = []
        for index in routine.days.indices {
            if let weekday = routine.days[index].weekday, !used.contains(weekday) {
                used.insert(weekday)
            } else {
                routine.days[index].weekday = nil
            }
        }
        let order = [2, 3, 4, 5, 6, 7, 1]
        for index in routine.days.indices where routine.days[index].weekday == nil {
            if let free = order.first(where: { !used.contains($0) }) {
                routine.days[index].weekday = free
                used.insert(free)
            }
        }
        if routine.days.count > 7 { routine.days = Array(routine.days.prefix(7)) }
    }
}

struct DayRoute: Hashable, Identifiable {
    let dayId: String
    var id: String { dayId }
}

private struct DayRow: View {
    let day: RoutineDay
    let schedule: RoutineSchedule
    let isNext: Bool
    let editor: RoutineEditor

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack(spacing: DSSpacing.s) {
                Text(day.name)
                    .font(DSFont.body)
                    .foregroundStyle(DSColor.primaryText)
                if isNext {
                    StatusPill("Next", systemImage: "arrow.right.circle.fill", kind: .accent)
                }
            }
            Text(subtitle)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.secondaryText)
                .lineLimit(2)
        }
        .padding(.vertical, DSSpacing.xs)
    }

    private var subtitle: String {
        var parts: [String] = []
        if schedule == .weekly, let weekday = day.weekday { parts.append(Calendar.current.weekdayName(weekday)) }
        if day.slots.isEmpty {
            parts.append("No exercises yet")
        } else {
            parts.append(day.slots.map { editor.name(of: $0.exerciseId) }.joined(separator: ", "))
        }
        return parts.joined(separator: " · ")
    }
}
