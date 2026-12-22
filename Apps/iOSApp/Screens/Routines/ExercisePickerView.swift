import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// Sheet for choosing an exercise from the library: suggestions, recent, then search results.
struct ExercisePickerView: View {
    let title: String
    /// Shown first, e.g. similar exercises when choosing a substitute.
    var suggested: [ExerciseListItem] = []
    var suggestedTitle = "Similar exercises"
    /// Already used here, hidden from the list.
    var excluding: Set<String> = []
    let onPick: (Exercise) -> Void

    @Environment(\.exerciseRepository) private var repository
    @Environment(\.dismiss) private var dismiss
    @State private var query = ExerciseQuery()
    @State private var results: [ExerciseListItem] = []
    @State private var recent: [ExerciseListItem] = []

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    let suggestions = suggested.filter { !excluding.contains($0.id) }
                    if !suggestions.isEmpty {
                        Section(suggestedTitle) { ForEach(suggestions) { row($0) } }
                    }
                    let recents = recent.filter { !excluding.contains($0.id) }
                    if !recents.isEmpty {
                        Section("Recent") { ForEach(recents) { row($0) } }
                    }
                }
                Section(query.isEmpty ? "All exercises" : "Results") {
                    ForEach(results.filter { !excluding.contains($0.id) }) { row($0) }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(DSColor.background)
            .overlay {
                if !query.isEmpty && results.isEmpty {
                    EmptyStateView(systemImage: "magnifyingglass", title: "No exercises found",
                                   message: "Create it as a custom exercise in the Library tab.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search name or alias")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task(id: query) {
                guard let repository else { return }
                do {
                    for try await items in repository.observeSearch(query) { results = items }
                } catch {}
            }
            .task {
                recent = (try? await repository?.recent(limit: 5)) ?? []
            }
        }
    }

    private func row(_ item: ExerciseListItem) -> some View {
        Button {
            onPick(item.exercise)
            dismiss()
        } label: {
            ExerciseRow(item: item)
        }
        .tint(DSColor.primaryText)
    }
}
