import SwiftUI
import DesignSystem
import DomainModels
import Storage

struct TodayView: View {
    @AppStorage(PreferenceKey.calibrationTarget) private var calibrationTarget = CalibrationTarget.default
    @AppStorage(PreferenceKey.learningState) private var learningState = LearningState.calibration
    @Environment(\.routineRepository) private var routines
    @Environment(\.exerciseRepository) private var catalog
    @Environment(WorkoutCenter.self) private var workoutCenter
    @Environment(PhoneSyncService.self) private var sync
    @Environment(\.workoutRepository) private var workouts
    @State private var watchSession: WorkoutSession?

    @State private var activeRoutine: Routine?
    @State private var names: [String: String] = [:]
    @State private var hasLoaded = false

    @Environment(\.sensorChunkStore) private var chunkStore
    @State private var validSessions = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.m) {
                    if workoutCenter.activeSessionId != nil {
                        VStack(alignment: .leading, spacing: DSSpacing.s) {
                            Label("Workout in progress", systemImage: "record.circle")
                                .font(DSFont.sectionTitle)
                                .foregroundStyle(DSColor.accent)
                            Text(workoutCenter.activeTitle ?? "Workout")
                                .font(DSFont.body)
                            Button("Resume workout") { workoutCenter.isPresented = true }
                                .buttonStyle(.dsPrimary)
                        }
                        .dsCard()
                    } else {
                        Button("Start free workout") {
                            Task { await workoutCenter.start(context: nil, learningState: learningState) }
                        }
                        .buttonStyle(.dsPrimary)

                        Text("Logged on iPhone, without wrist motion. Start on the Watch to record motion.")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.secondaryText)
                    }

                    if let watchSession {
                        VStack(alignment: .leading, spacing: DSSpacing.xs) {
                            Label("Live on Apple Watch", systemImage: "applewatch")
                                .font(DSFont.sectionTitle)
                                .foregroundStyle(DSColor.accent)
                            Text("\(watchSession.title) · \(watchSession.workingSetCount) sets so far")
                                .font(DSFont.body)
                            Text("Updates arrive as the Watch syncs. Edit it here after it ends.")
                                .font(DSFont.caption)
                                .foregroundStyle(DSColor.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .dsCard()
                    }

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
            .task(id: calibrationTarget) {
                guard let workouts, let chunkStore else { return }
                // Refreshes whenever History changes (new or edited workouts).
                do {
                    for try await _ in workouts.observeHistory(limit: 1) {
                        let report = try await CalibrationStore(workouts: workouts, chunks: chunkStore).report(target: calibrationTarget.rawValue)
                        validSessions = report.validSessionCount
                    }
                } catch {}
            }
            .task {
                guard let workouts else { return }
                do {
                    for try await session in workouts.observeActiveSession(source: .watch) { watchSession = session }
                } catch {}
            }
            .alert("Couldn't start", isPresented: Binding(get: { workoutCenter.errorMessage != nil },
                                                          set: { if !$0 { workoutCenter.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(workoutCenter.errorMessage ?? "")
            }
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
                if workoutCenter.activeSessionId == nil {
                    Button("Start \(day.name)") {
                        Task { await workoutCenter.start(context: RoutineContext(routine: routine, day: day), learningState: learningState) }
                    }
                    .buttonStyle(.dsPrimary)
                }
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
                await sync.pushContext()
                if let ids = routine?.allExerciseIds, let found = try? await catalog?.exercises(ids: ids) {
                    names = found.mapValues(\.displayName)
                }
                hasLoaded = true
            }
        } catch {}
    }
}
