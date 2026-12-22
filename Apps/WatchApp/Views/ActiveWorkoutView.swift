import WatchKit
import SwiftUI
import DesignSystem
import DomainModels

/// Paged workout screen: controls | current set | sets so far.
struct ActiveWorkoutView: View {
    @Environment(WatchWorkoutController.self) private var controller
    @State private var page = Page.set

    enum Page: Hashable { case controls, set, log }

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ControlsPage().tag(Page.controls)
                SetPage().tag(Page.set)
                SetsLogPage().tag(Page.log)
            }
            .tabViewStyle(.page)
        }
    }
}

/// Elapsed time, motion status, pause/resume and end.
struct ControlsPage: View {
    @Environment(WatchWorkoutController.self) private var controller
    @State private var confirmEnd = false

    var body: some View {
        if let session = controller.session {
            ScrollView {
                VStack(spacing: DSSpacing.s) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(WatchFormat.clock(session.activeDuration(at: context.date)))
                            .font(DSFont.displayValue.monospacedDigit())
                            .foregroundStyle(session.state == .paused ? DSColor.warning : DSColor.primaryText)
                    }
                    MotionStatusLabel(status: session.motionStatus, chunks: controller.chunkCount, gaps: controller.gapCount)
                    HStack {
                        if session.state == .paused {
                            Button("Resume", systemImage: "play.fill") { Task { await controller.resume() } }
                        } else {
                            Button("Pause", systemImage: "pause.fill") { Task { await controller.pause() } }
                        }
                        Button("End", systemImage: "xmark") { confirmEnd = true }
                            .tint(DSColor.danger)
                    }
                    .labelStyle(.iconOnly)
                    .font(DSFont.watchPrimary)
                }
            }
            .confirmationDialog("End workout?", isPresented: $confirmEnd) {
                Button("End workout", role: .destructive) { Task { await controller.end() } }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

struct MotionStatusLabel: View {
    let status: MotionCaptureStatus
    let chunks: Int
    let gaps: Int

    var body: some View {
        VStack(spacing: 2) {
            Label(status.displayName, systemImage: icon)
                .foregroundStyle(status == .recording ? DSColor.accent : DSColor.warning)
            if status == .recording {
                Text("\(chunks) chunks · \(gaps) gaps")
                    .foregroundStyle(DSColor.secondaryText)
            }
        }
        .font(DSFont.caption)
    }

    private var icon: String {
        switch status {
        case .recording: "waveform.path"
        case .denied: "hand.raised"
        default: "exclamationmark.triangle"
        }
    }
}

/// Current exercise: start a set, finish it, or rest.
struct SetPage: View {
    @Environment(WatchWorkoutController.self) private var controller
    @State private var showPicker = false
    @State private var entrySheet: SetEntry?

    var body: some View {
        if let session = controller.session {
            ScrollView {
                VStack(spacing: DSSpacing.s) {
                    if let timer = session.restTimer {
                        RestView(timer: timer)
                    }
                    if let exercise = controller.currentExercise {
                        Button { showPicker = true } label: {
                            VStack(spacing: 0) {
                                Text(controller.name(exercise.performedExerciseId))
                                    .font(DSFont.sectionTitle)
                                    .multilineTextAlignment(.center)
                                Text("Set \(exercise.sets.filter(\.isWorkingSet).count + 1)")
                                    .font(DSFont.caption)
                                    .foregroundStyle(DSColor.secondaryText)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Change exercise")

                        if let active = session.activeSet {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text(WatchFormat.clock(context.date.timeIntervalSince(active.startedAt)))
                                    .font(DSFont.displayValue.monospacedDigit())
                                    .foregroundStyle(DSColor.accent)
                            }
                            Button("Done") { entrySheet = controller.prefill() }
                                .buttonStyle(.dsPrimary)
                            Button("Cancel set", role: .destructive) { controller.cancelSet() }
                                .font(DSFont.caption)
                        } else {
                            Button("Start set") { controller.beginSet() }
                                .buttonStyle(.dsPrimary)
                                .disabled(session.state != .recording)
                            Button("Log without timing") { entrySheet = controller.prefill() }
                                .font(DSFont.caption)
                        }
                    } else if let next = controller.remainingSlots.first, let exercise = controller.exercisesById[next.exerciseId] {
                        Text("Up next")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.secondaryText)
                        Button(exercise.displayName) { controller.choose(exercise: exercise, slot: next) }
                            .buttonStyle(.dsPrimary)
                        Button("Other exercise") { showPicker = true }
                            .font(DSFont.caption)
                    } else {
                        Text("Pick what you're doing first.")
                            .font(DSFont.body)
                            .multilineTextAlignment(.center)
                        Button("Choose exercise") { showPicker = true }
                            .buttonStyle(.dsPrimary)
                    }
                    if session.state == .paused {
                        Label("Paused", systemImage: "pause.circle")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.warning)
                    }
                }
                .padding(.horizontal, DSSpacing.xs)
            }
            .sheet(isPresented: $showPicker) { WatchExercisePicker() }
            .sheet(item: Binding(get: { entrySheet.map(IdentifiedEntry.init) }, set: { entrySheet = $0?.entry })) { item in
                WatchSetEntryView(initial: item.entry)
            }
        }
    }
}

struct IdentifiedEntry: Identifiable {
    let id = UUID()
    let entry: SetEntry
}

/// Rest countdown. Zero is only a prompt and a haptic; nothing starts by itself.
struct RestView: View {
    let timer: RestTimer
    @Environment(WatchWorkoutController.self) private var controller
    @State private var notified = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = timer.remaining(at: context.date)
            VStack(spacing: DSSpacing.xs) {
                Text(remaining > 0 ? "Rest" : "Rest done")
                    .font(DSFont.caption)
                    .foregroundStyle(remaining > 0 ? DSColor.secondaryText : DSColor.accent)
                Text(remaining > 0 ? WatchFormat.clock(remaining) : "+" + WatchFormat.clock(-remaining))
                    .font(DSFont.displayValue.monospacedDigit())
                    .foregroundStyle(remaining > 0 ? DSColor.primaryText : DSColor.accent)
                HStack {
                    Button("+15") { controller.updateRest { $0.add(seconds: 15) } }
                    Button(timer.isPaused ? "Resume rest" : "Pause rest", systemImage: timer.isPaused ? "play.fill" : "pause.fill") {
                        controller.updateRest { timer.isPaused ? $0.resume(at: .now) : $0.pause(at: .now) }
                    }
                    .labelStyle(.iconOnly)
                    Button("Skip rest", systemImage: "forward.end.fill") { controller.skipRest() }
                        .labelStyle(.iconOnly)
                }
                .font(DSFont.caption)
            }
            .onChange(of: remaining <= 0) { _, done in
                if done && !notified {
                    notified = true
                    WKInterfaceDevice.current().play(.notification)
                }
            }
        }
    }
}

/// Every set logged so far, newest exercise first. Tap an exercise to make it current.
struct SetsLogPage: View {
    @Environment(WatchWorkoutController.self) private var controller

    var body: some View {
        if let session = controller.session {
            List {
                if session.exercises.isEmpty {
                    Text("No sets yet").foregroundStyle(DSColor.secondaryText)
                }
                ForEach(session.exercises.reversed()) { exercise in
                    Section(controller.name(exercise.performedExerciseId)) {
                        Button("Make current") { controller.select(workoutExercise: exercise.id) }
                            .font(DSFont.caption)
                        ForEach(exercise.sets) { set in
                            HStack {
                                Text(set.entry.isWarmup ? "W" : "\(set.setIndex + 1)")
                                    .foregroundStyle(DSColor.accent)
                                Text(WatchFormat.set(set.entry))
                                Spacer()
                                if !set.sensorChunkIds.isEmpty {
                                    Image(systemName: "waveform.path")
                                        .foregroundStyle(DSColor.secondaryText)
                                        .accessibilityLabel("Has motion data")
                                }
                            }
                            .font(DSFont.body.monospacedDigit())
                        }
                    }
                }
            }
        }
    }
}

