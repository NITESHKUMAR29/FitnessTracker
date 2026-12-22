import SwiftUI
import DesignSystem

struct HistoryView: View {
    var body: some View {
        NavigationStack {
            EmptyStateView(
                systemImage: "clock.arrow.circlepath",
                title: "No workouts yet",
                message: "Completed workouts and their sets will show here."
            )
            .background(DSColor.background)
            .navigationTitle("History")
        }
    }
}
