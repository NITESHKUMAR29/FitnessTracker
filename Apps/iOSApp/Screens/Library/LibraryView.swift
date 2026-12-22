import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// Exercise library: offline search, filters, favorites, recent and custom exercises (PRD §4.5).
struct LibraryView: View {
    @Environment(\.exerciseRepository) private var repository
    @State private var query = ExerciseQuery()
    @State private var results: [ExerciseListItem] = []
    @State private var recent: [ExerciseListItem] = []
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    @State private var isCreating = false
    @State private var path: [ExerciseRoute] = DebugLaunch.initialExerciseId.map { [ExerciseRoute(id: $0)] } ?? []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                LibraryFilterBar(query: $query)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listSectionSpacing(.compact)
                if query.isEmpty {
                    browseSections
                } else {
                    resultSection
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(DSColor.background)
            .overlay { emptyResults }
            .navigationTitle("Library")
            .searchable(text: $query.text, prompt: "Search name or alias")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New custom exercise", systemImage: "plus") { isCreating = true }
                }
            }
            .navigationDestination(for: ExerciseRoute.self) { route in
                ExerciseDetailView(exerciseId: route.id)
            }
            .sheet(isPresented: $isCreating) {
                CustomExerciseForm(editing: nil, initialName: query.text)
            }
            .task(id: query) { await observeResults() }
            .task { await observeRecent() }
            .alert("Library error", isPresented: .constant(errorMessage != nil), presenting: errorMessage) { _ in
                Button("OK") { errorMessage = nil }
            } message: { Text($0) }
        }
    }

    // MARK: Sections

    @ViewBuilder private var browseSections: some View {
        let favorites = results.filter(\.isFavorite)
        if !favorites.isEmpty {
            Section("Favorites") {
                ForEach(favorites) { ExerciseRowLink(item: $0) }
            }
        }
        if !recent.isEmpty {
            Section("Recent") {
                ForEach(recent.prefix(5)) { ExerciseRowLink(item: $0) }
            }
        }
        Section {
            ForEach(results) { ExerciseRowLink(item: $0) }
        } header: {
            Text("All exercises · \(results.count)")
        }
    }

    @ViewBuilder private var resultSection: some View {
        if !results.isEmpty {
            Section {
                ForEach(results) { ExerciseRowLink(item: $0) }
            } header: {
                Text(results.count == 1 ? "1 exercise" : "\(results.count) exercises")
            }
        }
    }

    /// PRD §4.7: "No exercises found" with filter reset and create custom.
    @ViewBuilder private var emptyResults: some View {
        if hasLoaded && results.isEmpty && !query.isEmpty {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: "No exercises found",
                message: query.hasFilters ? "Try fewer filters, or add it as a custom exercise." : "Add it as a custom exercise."
            ) {
                VStack(spacing: DSSpacing.s) {
                    Button("Create custom exercise") { isCreating = true }
                        .buttonStyle(.dsPrimary)
                    if query.hasFilters {
                        Button("Reset filters") { query.clearFilters() }
                            .frame(minHeight: DSLayout.minTapHeight)
                    }
                }
                .frame(maxWidth: 280)
            }
        }
    }

    // MARK: Data

    private func observeResults() async {
        guard let repository else { return }
        do {
            for try await items in repository.observeSearch(query) {
                results = items
                hasLoaded = true
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func observeRecent() async {
        guard let repository else { return }
        do {
            for try await items in repository.observeRecent(limit: 5) { recent = items }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Navigation value for an exercise detail screen.
struct ExerciseRoute: Hashable {
    let id: String
}

struct ExerciseRowLink: View {
    let item: ExerciseListItem

    var body: some View {
        NavigationLink(value: ExerciseRoute(id: item.id)) {
            ExerciseRow(item: item)
        }
    }
}

struct ExerciseRow: View {
    let item: ExerciseListItem

    private var subtitle: String {
        let equipment = item.exercise.equipment.map(\.displayName).joined(separator: ", ")
        let muscles = item.exercise.primaryMuscles.map(\.displayName).joined(separator: ", ")
        return [equipment, muscles].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DSSpacing.s) {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text(item.exercise.displayName)
                    .font(DSFont.body)
                    .foregroundStyle(DSColor.primaryText)
                Text(subtitle)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.secondaryText)
            }
            Spacer(minLength: DSSpacing.s)
            if item.exercise.source == .custom {
                Text("Custom")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.secondaryText)
            }
            if item.isFavorite {
                Image(systemName: "star.fill")
                    .foregroundStyle(DSColor.accent)
                    .accessibilityLabel("Favorite")
            }
        }
        .padding(.vertical, DSSpacing.xs)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    LibraryView()
        .environment(\.exerciseRepository, PreviewData.repository)
        .tint(DSColor.accent)
}
