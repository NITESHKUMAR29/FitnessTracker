import SwiftUI
import DesignSystem

struct WatchStartView: View {
    @Environment(WatchWorkoutController.self) private var controller
    @State private var starting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DSSpacing.s) {
                    Button {
                        starting = true
                        Task {
                            await controller.start()
                            starting = false
                        }
                    } label: {
                        Label("Start workout", systemImage: "figure.strengthtraining.traditional")
                    }
                    .buttonStyle(.dsPrimary)
                    .disabled(starting)

                    Text("Logs your sets and records wrist motion while the workout runs.")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.secondaryText)
                        .multilineTextAlignment(.center)

                    if controller.pendingWorkouts > 0 {
                        Label("\(controller.pendingWorkouts) waiting to sync", systemImage: "arrow.triangle.2.circlepath")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.secondaryText)
                    }
                }
                .padding(.horizontal, DSSpacing.s)
            }
            .navigationTitle("FitTrack")
        }
    }
}
