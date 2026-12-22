import SwiftUI
import DesignSystem
import DomainModels

struct WorkoutSummaryView: View {
    let session: WorkoutSession
    @Environment(WatchWorkoutController.self) private var controller

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSSpacing.s) {
                Label("Workout saved", systemImage: "checkmark.circle.fill")
                    .font(DSFont.watchPrimary)
                    .foregroundStyle(DSColor.accent)
                row("Time", WatchFormat.clock(session.activeDuration(at: session.endedAt ?? .now)))
                row("Exercises", "\(session.exercises.filter { !$0.sets.isEmpty }.count)")
                row("Sets", "\(session.workingSetCount)")
                row("Motion", session.motionStatus == .recording ? "\(controller.chunkCount) chunks" : session.motionStatus.displayName)
                if controller.gapCount > 0 { row("Gaps", "\(controller.gapCount)") }
                Text("Stored on the Watch until the iPhone confirms it has a copy.")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.secondaryText)
                Button("Done") { controller.dismissSummary() }
                    .buttonStyle(.dsPrimary)
            }
            .padding(.horizontal, DSSpacing.s)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(DSColor.secondaryText)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(DSFont.body)
    }
}

enum WatchFormat {
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func set(_ entry: SetEntry) -> String {
        var parts: [String] = []
        if let reps = entry.repCount { parts.append("\(reps)×") }
        if let d = entry.durationSeconds { parts.append(clock(TimeInterval(d))) }
        if let load = entry.load { parts.append(load.displayText) }
        if entry.isWarmup { parts.append("W") }
        return parts.joined(separator: " ")
    }
}
