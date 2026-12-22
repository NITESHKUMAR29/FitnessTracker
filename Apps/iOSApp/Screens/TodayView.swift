import SwiftUI
import DesignSystem
import DomainModels

struct TodayView: View {
    @AppStorage(PreferenceKey.calibrationTarget) private var calibrationTarget = CalibrationTarget.default
    @AppStorage(PreferenceKey.learningState) private var learningState = LearningState.calibration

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

                    VStack(alignment: .leading, spacing: DSSpacing.s) {
                        Text("Next routine")
                            .font(DSFont.sectionTitle)
                        Text("No routine yet. Build one in Routines, or start a free workout.")
                            .font(DSFont.body)
                            .foregroundStyle(DSColor.secondaryText)
                    }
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
        }
    }
}
