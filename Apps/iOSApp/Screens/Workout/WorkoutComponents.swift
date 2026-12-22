import SwiftUI
import DesignSystem
import DomainModels

enum WorkoutFormat {
    /// "1:05:09" or "12:04".
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "8 reps · 60 kg · Left" for a logged set.
    static func set(_ entry: SetEntry) -> String {
        var parts: [String] = []
        if let reps = entry.repCount {
            parts.append((reps == 1 ? "1 rep" : "\(reps) reps") + (entry.repCountMeaning == .perSide ? " /side" : ""))
        }
        if let duration = entry.durationSeconds { parts.append(Duration.restText(duration)) }
        if let load = entry.load { parts.append(load.displayText + (load.semantics == .perHand || load.semantics == .perImplement ? " each" : "")) }
        if entry.side != .both { parts.append(entry.side.displayName) }
        if entry.completion != .completed { parts.append(entry.completion.displayName) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// One logged set: number, summary, warm-up badge.
struct SetRow: View {
    let set: WorkoutSet

    var body: some View {
        HStack(spacing: DSSpacing.s) {
            Text(set.entry.isWarmup ? "W" : "\(set.setIndex + 1)")
                .font(DSFont.body.monospacedDigit().weight(.semibold))
                .foregroundStyle(set.entry.isWarmup ? DSColor.warning : DSColor.accent)
                .frame(minWidth: 24)
                .accessibilityLabel(set.entry.isWarmup ? "Warm-up set" : "Set \(set.setIndex + 1)")
            Text(WorkoutFormat.set(set.entry))
                .font(DSFont.body)
                .foregroundStyle(DSColor.primaryText)
            Spacer()
            if set.labelStatus != .confirmed {
                Label(set.labelStatus.displayName, systemImage: set.labelStatus == .uncertain ? "questionmark.circle" : "nosign")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.warning)
            }
            if !set.sensorChunkIds.isEmpty {
                Image(systemName: "waveform.path")
                    .foregroundStyle(DSColor.secondaryText)
                    .accessibilityLabel("Has wrist motion")
            }
            if let notes = set.entry.notes {
                Image(systemName: "note.text")
                    .foregroundStyle(DSColor.secondaryText)
                    .accessibilityLabel("Note: \(notes)")
            }
        }
    }
}

/// Rest countdown with pause, +15/+30 and skip (PRD §12.3). Reaching zero only changes the label.
struct RestBanner: View {
    let timer: RestTimer
    let onChange: (RestAction) -> Void

    enum RestAction {
        case pause, resume, add(Int), skip
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = timer.remaining(at: context.date)
            VStack(alignment: .leading, spacing: DSSpacing.s) {
                HStack {
                    Label(remaining > 0 ? "Rest" : "Rest done", systemImage: remaining > 0 ? "timer" : "checkmark.circle")
                        .font(DSFont.sectionTitle)
                        .foregroundStyle(remaining > 0 ? DSColor.primaryText : DSColor.accent)
                    Spacer()
                    Text(remaining > 0 ? WorkoutFormat.clock(remaining) : "+" + WorkoutFormat.clock(-remaining))
                        .font(DSFont.displayValue.monospacedDigit())
                        .foregroundStyle(remaining > 0 ? DSColor.primaryText : DSColor.accent)
                        .contentTransition(.numericText())
                }
                HStack {
                    Button(timer.isPaused ? "Resume" : "Pause", systemImage: timer.isPaused ? "play.fill" : "pause.fill") {
                        onChange(timer.isPaused ? .resume : .pause)
                    }
                    Spacer()
                    Button("+15s") { onChange(.add(15)) }
                    Button("+30s") { onChange(.add(30)) }
                    Spacer()
                    Button("Skip", systemImage: "forward.end.fill") { onChange(.skip) }
                }
                .buttonStyle(.bordered)
                .labelStyle(.iconOnly)
                .font(DSFont.body)
                .lineLimit(1)
            }
            .accessibilityElement(children: .contain)
        }
    }
}

/// Small provenance label next to a prefilled value (PRD §13.3).
struct ProvenanceTag: View {
    let provenance: ValueProvenance?

    var body: some View {
        if let provenance, provenance != .userConfirmed {
            Text(provenance.displayName)
                .font(DSFont.caption)
                .foregroundStyle(DSColor.secondaryText)
                .padding(.horizontal, DSSpacing.s)
                .padding(.vertical, 2)
                .background(DSColor.accentSubtle, in: Capsule())
        }
    }
}
