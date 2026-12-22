import SwiftUI
import DesignSystem

struct RoutinesView: View {
    var body: some View {
        NavigationStack {
            EmptyStateView(
                systemImage: "list.bullet.rectangle",
                title: "Build your first routine",
                message: "Splits like Push/Pull/Legs or Upper/Lower. A routine is never required to start a workout."
            ) {
                Button("New routine") {}
                    .buttonStyle(.dsPrimary)
                    .disabled(true)
                    .frame(maxWidth: 240)
            }
            .background(DSColor.background)
            .navigationTitle("Routines")
        }
    }
}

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
