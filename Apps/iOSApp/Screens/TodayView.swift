import SwiftUI
import DesignSystem
import DomainModels
import Storage

struct TodayView: View {
    @AppStorage(PreferenceKey.calibrationTarget) private var calibrationTarget = CalibrationTarget.default
    @AppStorage(PreferenceKey.learningState) private var learningState = LearningState.calibration
    @Environment(\.routineRepository) private var routines
    @Environment(\.exerciseRepository) private var catalog

    @State private var activeRoutine: Routine?
    @State private var names: [String: String] = [:]
    @State private var hasLoaded = false

    // Replaced by a real count once sessions are stored.
    private let validSessions = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.m) {
                    Button("Start free workout") {}
                        .buttonStyle(.dsPrimary)
                        .disabled(true)
                        .accessibilityHint("Available once workout capture is built")

                    Text("Workout capture arrives in Milestone 3. Until then, build your library and routines.")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.secondaryText)

                    nextRoutineCard
                        .dsCard()

                    VStack(alignment: .leading, spacing: DSSpacing.s) {
                        HStack {
                            Text("Recognition")
                                .font(DSFont.sectionTitle)
                            Spacer()
                            StatusPill(learningState.displayName, systemImage: "waveform.path.ecg", kind: .accent)
                        }
                        Text("Session \(validSessions) of \(calibrationTarget.rawValue)")
                            .font(DSFont.body)
                        Text("Suggestions turn on per exercise once it has enough labeled sets.")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.secondaryText)
                    }
                    .dsCard()
                }
                .padding(DSSpacing.m)
            }
            .background(DSColor.background)
            .navigationTitle("Today")
            .task { await observeActiveRoutine() }
        }
    }

    @ViewBuilder private var nextRoutineCard: some View {
        VStack(alignment: .leading, spacing: DSSpacing.s) {
            Text("Next routine")
                .font(DSFont.sectionTitle)
            if let routine = activeRoutine, let day = routine.plannedDay(on: Date()) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: DSSpacing.xs) {
                        Text(day.name)
                            .font(DSFont.body.weight(.semibold))
                            .foregroundStyle(DSColor.primaryText)
                        Text(dayCaption(routine: routine, day: day))
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.secondaryText)
                    }
                    Spacer()
                    if routine.schedule == .rotation && routine.days.count > 1 {
                        Menu {
                            ForEach(routine.days) { other in
                                Button(other.name) { Task { try? await routines?.setNextDay(routineId: routine.id, dayId: other.id) } }
                            }
                        } label: {
                            Label("Change day", systemImage: "arrow.left.arrow.right")
                                .font(DSFont.caption)
                        }
                    }
                }
                if !day.slots.isEmpty {
                    VStack(alignment: .leading, spacing: DSSpacing.xs) {
                        ForEach(day.slots.prefix(6)) { slot in
                            HStack {
                                Text(names[slot.exerciseId] ?? "…")
                                    .font(DSFont.body)
                                    .foregroundStyle(DSColor.primaryText)
                                Spacer()
                                Text(SlotSummary.text(slot).components(separatedBy: " · ").first ?? "")
                                    .font(DSFont.caption)
                                    .foregroundStyle(DSColor.secondaryText)
                            }
                        }
                        if day.slots.count > 6 {
                            Text("+ \(day.slots.count - 6) more")
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.secondaryText)
                        }
                    }
                }
                Button("Start \(day.name)") {}
                    .buttonStyle(.dsPrimary)
                    .disabled(true)
                    .accessibilityHint("Available once workout capture is built")
            } else if hasLoaded {
                Text(activeRoutine == nil
                     ? "No active routine. Pick one in Routines, or start a free workout."
                     : "The active routine has no days yet.")
                    .font(DSFont.body)
                    .foregroundStyle(DSColor.secondaryText)
            }
        }
    }

    private func dayCaption(routine: Routine, day: RoutineDay) -> String {
        var parts = [routine.name]
        if routine.schedule == .weekly, let weekday = day.weekday {
            parts.append(routine.isTrainingDay(Date()) ? "today" : Calendar.current.weekdayName(weekday))
        }
        parts.append(day.slots.count == 1 ? "1 exercise" : "\(day.slots.count) exercises")
        return parts.joined(separator: " · ")
    }

    private func observeActiveRoutine() async {
        guard let routines else { hasLoaded = true; return }
        do {
            for try await routine in routines.observeActiveRoutine() {
                activeRoutine = routine
                if let ids = routine?.allExerciseIds, let found = try? await catalog?.exercises(ids: ids) {
                    names = found.mapValues(\.displayName)
                }
                hasLoaded = true
            }
        } catch {}
    }
}
