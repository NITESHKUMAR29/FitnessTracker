import SwiftUI
import DesignSystem

@main
struct FitTrackWatchApp: App {
    var body: some Scene {
        WindowGroup {
            WatchStartView()
                .tint(DSColor.accent)
        }
    }
}

struct WatchStartView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: DSSpacing.s) {
                Spacer(minLength: 0)
                Text("Ready")
                    .font(DSFont.watchPrimary)
                    .foregroundStyle(DSColor.primaryText)
                Button("Start") {}
                    .buttonStyle(.dsPrimary)
                    .disabled(true)
                Text("Workout capture arrives in Milestone 3.")
                    .font(DSFont.caption)
                    .foregroundStyle(DSColor.secondaryText)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DSSpacing.s)
            .navigationTitle("FitTrack")
        }
    }
}

#Preview {
    WatchStartView()
}
