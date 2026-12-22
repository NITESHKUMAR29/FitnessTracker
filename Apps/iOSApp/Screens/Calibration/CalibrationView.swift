import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// S1 calibration dashboard (M5): session count, per-exercise coverage, quality report,
/// raw data retention and research export. Never shows accuracy (PRD §4.7).
struct CalibrationView: View {
    @AppStorage(PreferenceKey.calibrationTarget) private var calibrationTarget = CalibrationTarget.default
    @AppStorage(PreferenceKey.routineAwareRanking) private var routineAware = true
    @AppStorage(PreferenceKey.learningState) private var learningState = LearningState.calibration
    @Environment(\.workoutRepository) private var workouts
    @Environment(\.sensorChunkStore) private var chunks
    @Environment(\.exerciseRepository) private var catalog

    @State private var report: CalibrationReport?
    @State private var names: [String: String] = [:]
    @State private var usage: (chunks: Int, bytes: Int) = (0, 0)
    @State private var unused: [UUID] = []
    @State private var exportURL: URL?
    @State private var exporting = false
    @State private var confirmDeleteAll = false
    @State private var errorMessage: String?

    /// Initial raw-data cap (PRD §20.3); exceeding it only warns, nothing is purged automatically.
    static let rawCapBytes = 500 * 1024 * 1024

    var body: some View {
        Form {
            Section {
                LabeledContent("State", value: learningState.displayName)
                LabeledContent("Valid sessions", value: "\(report?.validSessionCount ?? 0) of \(calibrationTarget.rawValue)")
                LabeledContent("Exercises with enough data", value: "\(report?.eligibleExercises.count ?? 0)")
                if let report, report.isReadyForSuggestions {
                    Label("Ready for suggestions once the model exists (M6+)", systemImage: "checkmark.seal")
                        .foregroundStyle(DSColor.accent)
                }
            } footer: {
                Text("A session counts when it ran at least 10 minutes on the Watch with usable wrist motion and at least one confirmed set. No accuracy is shown until enough of your own labeled sets exist to test against.")
            }

            Section {
                if let exercises = report?.exercises, !exercises.isEmpty {
                    ForEach(exercises) { exercise in
                        ExerciseCoverageRow(name: names[exercise.exerciseId] ?? exercise.exerciseId, coverage: exercise)
                    }
                } else {
                    Text("No labeled sets with motion yet. Log sets on the Watch with Start set → Done.")
                        .foregroundStyle(DSColor.secondaryText)
                }
            } header: {
                Text("Exercise coverage")
            } footer: {
                Text("An exercise is eligible after 5 confirmed sets across 3 sessions on 2 different days.")
            }

            if let sessions = report?.sessions, !sessions.isEmpty {
                Section("Session quality") {
                    ForEach(sessions.sorted { $0.startedAt > $1.startedAt }) { session in
                        NavigationLink(value: session.sessionId) { SessionQualityRow(session: session) }
                    }
                }
            }

            Section {
                LabeledContent("Raw motion data", value: ByteCountFormatter.string(fromByteCount: Int64(usage.bytes), countStyle: .file))
                LabeledContent("Chunks", value: "\(usage.chunks)")
                if usage.bytes > Self.rawCapBytes {
                    Label("Above the 500 MB guideline. Consider deleting raw data you no longer need.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DSColor.warning)
                }
                if !unused.isEmpty {
                    Button("Delete raw data of excluded or deleted workouts (\(unused.count))") {
                        Task { await deleteUnused() }
                    }
                }
                Button("Delete all raw motion data", role: .destructive) { confirmDeleteAll = true }
                    .disabled(usage.chunks == 0)
            } header: {
                Text("Raw data")
            } footer: {
                Text("Deleting raw data keeps your workout history and labels. Data still on the Watch waiting to sync is not affected.")
            }

            Section {
                if let exportURL {
                    ShareLink(item: exportURL) { Label("Share research export", systemImage: "square.and.arrow.up") }
                } else {
                    Button {
                        Task { await export() }
                    } label: {
                        Label(exporting ? "Preparing…" : "Prepare research export", systemImage: "shippingbox")
                    }
                    .disabled(exporting)
                }
            } header: {
                Text("Model research")
            } footer: {
                Text("A folder with a copy of the database (see the training_label view), the raw chunk files and a README. It leaves the app only if you share it.")
            }

            Section {
                Picker("Calibration target", selection: $calibrationTarget) {
                    ForEach(CalibrationTarget.allCases) { Text("\($0.rawValue) sessions").tag($0) }
                }
                Toggle("Use routine to rank suggestions", isOn: $routineAware)
            }
        }
        .navigationTitle("AI & calibration")
        .navigationDestination(for: UUID.self) { WorkoutDetailView(sessionId: $0) }
        .task(id: calibrationTarget) { await reload() }
        .refreshable { await reload() }
        .confirmationDialog("Delete all raw motion data?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete raw data", role: .destructive) { Task { await deleteAll() } }
        } message: {
            Text("Workouts and set labels stay. Calibration progress drops to zero because sessions without motion don't count.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var store: CalibrationStore? {
        guard let workouts, let chunks else { return nil }
        return CalibrationStore(workouts: workouts, chunks: chunks)
    }

    private func reload() async {
        guard let store else { return }
        do {
            let report = try await store.report(target: calibrationTarget.rawValue)
            self.report = report
            usage = try await store.chunks.usage()
            unused = try await store.unusedChunkSessions()
            if let found = try await catalog?.exercises(ids: Set(report.exercises.map(\.exerciseId))) {
                names = found.mapValues(\.displayName)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteUnused() async {
        do {
            for id in unused { try await chunks?.deleteChunks(sessionId: id) }
        } catch { errorMessage = error.localizedDescription }
        await reload()
    }

    private func deleteAll() async {
        do { try await chunks?.deleteAll() } catch { errorMessage = error.localizedDescription }
        exportURL = nil
        await reload()
    }

    private func export() async {
        guard let store else { return }
        exporting = true
        defer { exporting = false }
        do {
            exportURL = try await store.exportResearchBundle(to: FileManager.default.temporaryDirectory)
        } catch {
            errorMessage = "Export failed: \(error.localizedDescription)"
        }
    }
}

private struct ExerciseCoverageRow: View {
    let name: String
    let coverage: ExerciseCalibration
    private let policy = CalibrationPolicy.default

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack {
                Text(name).font(DSFont.body)
                Spacer()
                if coverage.isEligible {
                    StatusPill("Eligible", systemImage: "checkmark", kind: .accent)
                }
            }
            Text("\(coverage.labeledSets)/\(policy.minSetsPerExercise) sets · \(coverage.sessions)/\(policy.minSessionsPerExercise) sessions · \(coverage.days)/\(policy.minDaysPerExercise) days")
                .font(DSFont.caption.monospacedDigit())
                .foregroundStyle(DSColor.secondaryText)
            ProgressView(value: progress)
                .tint(coverage.isEligible ? DSColor.accent : DSColor.secondaryText)
                .accessibilityLabel("Coverage \(Int(progress * 100)) percent")
        }
    }

    private var progress: Double {
        let parts = [
            min(1, Double(coverage.labeledSets) / Double(policy.minSetsPerExercise)),
            min(1, Double(coverage.sessions) / Double(policy.minSessionsPerExercise)),
            min(1, Double(coverage.days) / Double(policy.minDaysPerExercise)),
        ]
        return parts.reduce(0, +) / Double(parts.count)
    }
}

private struct SessionQualityRow: View {
    let session: SessionCalibration

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack {
                Text(session.title).font(DSFont.body)
                Spacer()
                if session.isValid {
                    StatusPill("Counts", systemImage: "checkmark", kind: .accent)
                } else {
                    StatusPill("Doesn't count", systemImage: "xmark", kind: .warning)
                }
            }
            Text("\(session.startedAt.formatted(date: .abbreviated, time: .omitted)) · \(Int(session.activeMinutes)) min · \(session.labeledSets) labeled sets · \(Int(session.coverage.meanRateHz.rounded())) Hz · \(session.coverage.gapCount) gaps")
                .font(DSFont.caption)
                .foregroundStyle(DSColor.secondaryText)
            ForEach(session.issues, id: \.self) { issue in
                Text(issue.message)
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.warning)
            }
        }
    }
}
