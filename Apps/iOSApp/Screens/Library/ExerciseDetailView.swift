import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// Exercise detail (PRD §4.5): instructions, muscles, equipment, movement and tracking capability.
struct ExerciseDetailView: View {
    let exerciseId: String

    @Environment(\.exerciseRepository) private var repository
    @Environment(\.dismiss) private var dismiss
    @State private var item: ExerciseListItem?
    @State private var hasLoaded = false
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let item {
                content(item)
            } else if hasLoaded {
                EmptyStateView(systemImage: "questionmark.circle", title: "Exercise not found", message: "It may have been deleted.")
            } else {
                ProgressView()
            }
        }
        .background(DSColor.background)
        .navigationBarTitleDisplayMode(.inline)
        .task { await observe() }
        .task { try? await repository?.markUsed(exerciseId: exerciseId) }
        .alert("Something went wrong", isPresented: .constant(errorMessage != nil), presenting: errorMessage) { _ in
            Button("OK") { errorMessage = nil }
        } message: { Text($0) }
    }

    private func content(_ item: ExerciseListItem) -> some View {
        let exercise = item.exercise
        return List {
            Section {
                VStack(alignment: .leading, spacing: DSSpacing.s) {
                    Text(exercise.displayName)
                        .font(DSFont.screenTitle)
                        .foregroundStyle(DSColor.primaryText)
                    if !exercise.aliases.isEmpty {
                        Text("Also called \(exercise.aliases.joined(separator: ", "))")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.secondaryText)
                    }
                    HStack(spacing: DSSpacing.s) {
                        StatusPill(exercise.modality.displayName, systemImage: "figure.strengthtraining.traditional")
                        if exercise.source != .builtin {
                            StatusPill(exercise.source.displayName, systemImage: "person")
                        }
                        if !exercise.isActive {
                            StatusPill("Deleted", systemImage: "trash", kind: .danger)
                        }
                    }
                }
                .padding(.vertical, DSSpacing.xs)
            }

            if let instructions = exercise.instructions {
                Section("How to") {
                    Text(instructions)
                        .font(DSFont.body)
                        .foregroundStyle(DSColor.primaryText)
                }
            }

            Section("Muscles") {
                DetailRow("Primary", exercise.primaryMuscles.map(\.displayName))
                if !exercise.secondaryMuscles.isEmpty {
                    DetailRow("Secondary", exercise.secondaryMuscles.map(\.displayName))
                }
            }

            Section("Setup") {
                DetailRow("Equipment", exercise.equipment.map(\.displayName))
                DetailRow("Movement", exercise.movementPattern.map(\.displayName))
                DetailRow("Sides", [exercise.laterality.displayName])
            }

            Section("Logging") {
                DetailRow("Track by", [exercise.trackingMode.displayName])
                DetailRow("Weight means", [exercise.loadSemantics.displayName])
                if let rest = exercise.defaultRestSeconds {
                    DetailRow("Default rest", [Duration.seconds(rest).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated))])
                }
            }

            Section {
                ObservabilityRow(observability: exercise.wristObservability)
            } header: {
                Text("Watch tracking")
            } footer: {
                Text(observabilityFooter(exercise.wristObservability))
            }

            if exercise.isUserEditable && exercise.isActive {
                Section {
                    Button("Delete custom exercise", role: .destructive) { isConfirmingDelete = true }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(item.isFavorite ? "Remove from favorites" : "Add to favorites",
                       systemImage: item.isFavorite ? "star.fill" : "star") {
                    Task { await toggleFavorite(item) }
                }
                .disabled(!exercise.isActive)
            }
            if exercise.isUserEditable && exercise.isActive {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { isEditing = true }
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            CustomExerciseForm(editing: exercise)
        }
        .confirmationDialog("Delete “\(exercise.displayName)”?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: {
            Text("It disappears from the library. Workouts that already used it keep the name.")
        }
    }

    private func observabilityFooter(_ value: WristObservability) -> String {
        switch value {
        case .high: "Wrist motion clearly shows this exercise, so it's a good candidate for automatic recognition once there's enough calibration data."
        case .medium: "Wrist motion shows part of this exercise. Recognition will lean on your routine and history too."
        case .low: "The wrist barely moves. Expect to pick this exercise yourself; rep counting may be unreliable."
        case .notReliablyObservable: "The Watch can't reliably see this exercise. It is always logged manually and never predicted."
        }
    }

    // MARK: Actions

    private func observe() async {
        guard let repository else { hasLoaded = true; return }
        do {
            for try await value in repository.observeItem(id: exerciseId) {
                item = value
                hasLoaded = true
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func toggleFavorite(_ item: ExerciseListItem) async {
        do {
            try await repository?.setFavorite(!item.isFavorite, exerciseId: item.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete() async {
        do {
            try await repository?.deleteCustom(id: exerciseId)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct DetailRow: View {
    let title: String
    let values: [String]

    init(_ title: String, _ values: [String]) {
        self.title = title
        self.values = values
    }

    var body: some View {
        LabeledContent(title) {
            Text(values.isEmpty ? "–" : values.joined(separator: ", "))
                .multilineTextAlignment(.trailing)
                .foregroundStyle(DSColor.primaryText)
        }
        .font(DSFont.body)
    }
}

/// Icon + text, never color alone.
private struct ObservabilityRow: View {
    let observability: WristObservability

    private var icon: String {
        switch observability {
        case .high: "applewatch.radiowaves.left.and.right"
        case .medium, .low: "applewatch"
        case .notReliablyObservable: "applewatch.slash"
        }
    }

    var body: some View {
        LabeledContent {
            Text(observability.detailName)
                .foregroundStyle(DSColor.primaryText)
        } label: {
            Label(observability.displayName, systemImage: icon)
                .foregroundStyle(observability.allowsPrediction ? DSColor.accent : DSColor.secondaryText)
        }
        .font(DSFont.body)
    }
}

#Preview {
    NavigationStack {
        ExerciseDetailView(exerciseId: "dumbbell_bicep_curl")
    }
    .environment(\.exerciseRepository, PreviewData.repository)
    .tint(DSColor.accent)
}
