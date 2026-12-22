import SwiftUI
import DesignSystem
import DomainModels

@main
struct FitTrackWatchApp: App {
    @State private var controller = WatchWorkoutController()
    @State private var launched = false

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(controller)
                .tint(DSColor.accent)
                .task {
                    guard !launched else { return }
                    launched = true
                    await controller.restore()
                    await DemoWorkout.run(controller)
                }
        }
    }
}

struct WatchRootView: View {
    @Environment(WatchWorkoutController.self) private var controller

    var body: some View {
        @Bindable var controller = controller
        Group {
            if controller.session != nil {
                ActiveWorkoutView()
            } else if let finished = controller.lastFinished {
                WorkoutSummaryView(session: finished)
            } else {
                WatchStartView()
            }
        }
        .alert("Problem", isPresented: Binding(get: { controller.errorMessage != nil }, set: { if !$0 { controller.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(controller.errorMessage ?? "")
        }
    }
}

/// DEBUG-only demo data for screenshots (`-uiWatchDemo`).
enum DemoWorkout {
    @MainActor static func run(_ controller: WatchWorkoutController) async {
        #if DEBUG
        guard let mode = DebugLaunch.demo, controller.session == nil else { return }
        await controller.start()
        if let squat = controller.catalog.first(where: { $0.id == "barbell_back_squat" }) {
            controller.choose(exercise: squat)
            for reps in [8, 8] {
                controller.beginSet()
                controller.logSet(SetEntry(repCount: reps, load: SetLoad(value: 80, unit: .kg, semantics: .totalExternal)))
            }
            if mode == "active" { controller.skipRest() }
        }
        if mode == "summary" { await controller.end() }
        #endif
    }
}
