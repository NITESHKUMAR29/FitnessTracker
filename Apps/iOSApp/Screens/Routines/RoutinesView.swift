import SwiftUI
import DesignSystem
import DomainModels
import Storage
import Catalog

/// Routines tab (PRD §4.5, §6.1): list, create from scratch or a template, duplicate, archive, delete.
struct RoutinesView: View {
    @Environment(\.routineRepository) private var repository
    @AppStorage(PreferenceKey.defaultRestSeconds) private var defaultRest = RestDuration.default

    @State private var routines: [Routine] = []
    @State private var templates: [RoutineTemplate] = []
    @State private var hasLoaded = false
    @State private var path: [RoutineRoute] = []
    @State private var isNaming = false
    @State private var newName = ""
    @State private var pendingDelete: Routine?
    @State private var errorMessage: String?

    private var active: [Routine] { routines.filter(\.isActive) }
    private var others: [Routine] { routines.filter { !$0.isActive && !$0.isArchived } }
    private var archived: [Routine] { routines.filter(\.isArchived) }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if hasLoaded && routines.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .background(DSColor.background)
            .navigationTitle("Routines")
            .toolbar {
                ToolbarItem(placement: .primaryAction) { newMenu }
            }
            .navigationDestination(for: RoutineRoute.self) { route in
                RoutineDetailView(routineId: route.routineId, openDayId: route.dayId)
            }
            .alert("New routine", isPresented: $isNaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create") { Task { await createBlank() } }
            }
            .confirmationDialog(
                "Delete “\(pendingDelete?.name ?? "")”?",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { routine in
                Button("Delete routine", role: .destructive) { Task { await run { try await $0.delete(id: routine.id) } } }
            } message: { _ in
                Text("This can't be undone. Archive it instead to keep it out of the way.")
            }
            .alert("Routine error", isPresented: .constant(errorMessage != nil), presenting: errorMessage) { _ in
                Button("OK") { errorMessage = nil }
            } message: { Text($0) }
            .task { await observe() }
            .task { templates = (try? RoutineTemplate.bundled()) ?? [] }
        }
    }

    // MARK: Content

    private var list: some View {
        List {
            if !active.isEmpty {
                Section {
                    ForEach(active) { row($0) }
                } header: {
                    Text("Active")
                } footer: {
                    Text("Today shows the next day of the active routine.")
                }
            }
            if !others.isEmpty {
                Section(active.isEmpty ? "Routines" : "Other routines") {
                    ForEach(others) { row($0) }
                }
            }
            if !archived.isEmpty {
                Section("Archived") {
                    ForEach(archived) { row($0) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func row(_ routine: Routine) -> some View {
        NavigationLink(value: RoutineRoute(routineId: routine.id)) {
            RoutineRow(routine: routine)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = routine }
            Button(routine.isArchived ? "Unarchive" : "Archive", systemImage: "archivebox") {
                Task { await run { try await $0.setArchived(!routine.isArchived, id: routine.id) } }
            }
        }
        .swipeActions(edge: .leading) {
            Button("Duplicate", systemImage: "plus.square.on.square") {
                Task { await run { try await $0.duplicate(id: routine.id) } }
            }
            .tint(DSColor.accent)
        }
        .contextMenu {
            Button("Duplicate", systemImage: "plus.square.on.square") { Task { await run { try await $0.duplicate(id: routine.id) } } }
            Button(routine.isArchived ? "Unarchive" : "Archive", systemImage: "archivebox") {
                Task { await run { try await $0.setArchived(!routine.isArchived, id: routine.id) } }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = routine }
        }
    }

    /// PRD §4.7: "Build your first routine" plus template starter options; never blocks a free workout.
    private var emptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSSpacing.m) {
                VStack(alignment: .leading, spacing: DSSpacing.s) {
                    Text("Build your first routine")
                        .font(DSFont.sectionTitle)
                        .foregroundStyle(DSColor.primaryText)
                    Text("Start from a common split and change anything, or build your own. A routine is never required to start a workout.")
                        .font(DSFont.body)
                        .foregroundStyle(DSColor.secondaryText)
                }
                ForEach(templates) { template in
                    Button {
                        Task { await create(from: template) }
                    } label: {
                        TemplateCard(template: template)
                    }
                    .buttonStyle(.plain)
                }
                Button("Start from scratch") { newName = ""; isNaming = true }
                    .buttonStyle(.dsPrimary)
            }
            .padding(DSSpacing.m)
        }
    }

    private var newMenu: some View {
        Menu {
            Button("From scratch", systemImage: "square.and.pencil") { newName = ""; isNaming = true }
            Section("Templates") {
                ForEach(templates) { template in
                    Button(template.name) { Task { await create(from: template) } }
                }
            }
        } label: {
            Label("New routine", systemImage: "plus")
        }
    }

    // MARK: Actions

    private func observe() async {
        guard let repository else { hasLoaded = true; return }
        do {
            for try await value in repository.observeRoutines() {
                routines = value
                if !hasLoaded { openDebugRoute(value) }
                hasLoaded = true
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// DEBUG `-uiOpenRoutine <dayIndex|-1>`: opens the active routine (and a day) on launch.
    private func openDebugRoute(_ routines: [Routine]) {
        guard let dayIndex = DebugLaunch.openRoutineDayIndex, let routine = routines.first(where: \.isActive) else { return }
        let day = routine.days.indices.contains(dayIndex) ? routine.days[dayIndex].id : nil
        path = [RoutineRoute(routineId: routine.id, dayId: day)]
    }

    private func createBlank() async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let repository, !name.isEmpty else { return }
        do {
            let routine = try await repository.createBlank(name: name)
            path.append(RoutineRoute(routineId: routine.id))
        } catch {
            errorMessage = RoutineEditor.describe(error)
        }
    }

    private func create(from template: RoutineTemplate) async {
        guard let repository else { return }
        do {
            let routine = try await repository.create(from: template, defaultRestSeconds: defaultRest)
            path.append(RoutineRoute(routineId: routine.id))
        } catch {
            errorMessage = RoutineEditor.describe(error)
        }
    }

    private func run(_ action: (RoutineRepository) async throws -> Void) async {
        guard let repository else { return }
        do {
            try await action(repository)
        } catch {
            errorMessage = RoutineEditor.describe(error)
        }
    }
}

struct RoutineRoute: Hashable {
    let routineId: String
    var dayId: String?
}

private struct RoutineRow: View {
    let routine: Routine

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack {
                Text(routine.name)
                    .font(DSFont.body)
                    .foregroundStyle(DSColor.primaryText)
                if routine.isActive {
                    StatusPill("Active", systemImage: "checkmark.circle.fill", kind: .accent)
                }
            }
            Text("\(routine.splitType.displayName) · \(routine.days.count) \(routine.days.count == 1 ? "day" : "days") · \(routine.exerciseCount) exercises")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.secondaryText)
        }
        .padding(.vertical, DSSpacing.xs)
    }
}

private struct TemplateCard: View {
    let template: RoutineTemplate

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack {
                Text(template.name)
                    .font(DSFont.sectionTitle)
                    .foregroundStyle(DSColor.primaryText)
                Spacer()
                Image(systemName: "plus.circle")
                    .foregroundStyle(DSColor.accent)
                    .accessibilityHidden(true)
            }
            Text(template.summary)
                .font(DSFont.body)
                .foregroundStyle(DSColor.secondaryText)
            Text(template.days.map(\.name).joined(separator: " · "))
                .font(DSFont.caption)
                .foregroundStyle(DSColor.secondaryText)
        }
        .dsCard()
        .accessibilityElement(children: .combine)
        .accessibilityHint("Creates a routine from this template")
    }
}

#Preview {
    RoutinesView()
        .repositories(PreviewData.database)
        .tint(DSColor.accent)
}
