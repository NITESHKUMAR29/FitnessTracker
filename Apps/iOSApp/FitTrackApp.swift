import SwiftUI
import DesignSystem
import Storage
import Catalog
import DomainModels

@main
struct FitTrackApp: App {
    private let database: Result<AppDatabase, any Error>
    @State private var workoutCenter: WorkoutCenter?
    @State private var sync: PhoneSyncService?

    init() {
        database = AppStartup.openDatabase()
        if case .success(let database) = database {
            DebugLaunch.seedDemoRoutine(database)
            DebugLaunch.seedDemoWorkout(database)
            let workouts = WorkoutRepository(database: database)
            _workoutCenter = State(initialValue: WorkoutCenter(repository: workouts))
            let sync = PhoneSyncService(
                inbox: SyncInbox(workouts: workouts, chunks: AppStartup.chunkStore(database)),
                routines: RoutineRepository(database: database),
                catalog: ExerciseCatalogRepository(database: database)
            )
            sync.activate()
            _sync = State(initialValue: sync)
        }
    }

    var body: some Scene {
        WindowGroup {
            switch database {
            case .success(let database):
                if let workoutCenter, let sync {
                    RootView()
                        .repositories(database)
                        .environment(workoutCenter)
                        .environment(sync)
                        .tint(DSColor.accent)
                }
            case .failure(let error):
                DatabaseErrorView(error: error)
            }
        }
    }
}

enum AppTab: String, Hashable {
    case today, library, routines, history, settings
}

struct RootView: View {
    @State private var tab = DebugLaunch.initialTab ?? .today
    @Environment(WorkoutCenter.self) private var workoutCenter
    @Environment(PhoneSyncService.self) private var sync
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var center = workoutCenter
        tabs
            .onChange(of: scenePhase) { if scenePhase == .active { Task { await sync.pushContext() } } }
            .fullScreenCover(isPresented: $center.isPresented) {
                if let id = center.activeSessionId {
                    ActiveWorkoutView(sessionId: id)
                }
            }
            .task { await workoutCenter.observe() }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "sun.max", value: .today) {
                TodayView()
            }
            Tab("Library", systemImage: "books.vertical", value: .library) {
                LibraryView()
            }
            Tab("Routines", systemImage: "list.bullet.rectangle", value: .routines) {
                RoutinesView()
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: .history) {
                HistoryView()
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
        }
    }
}

/// DEBUG-only launch arguments so headless simulator runs can open a screen directly:
/// `simctl launch <udid> com.niteshkumar.fittrack -uiTab library -uiExercise dumbbell_bicep_curl`
enum DebugLaunch {
    static var initialTab: AppTab? {
        #if DEBUG
        value(after: "-uiTab").flatMap(AppTab.init(rawValue:))
        #else
        nil
        #endif
    }

    static var initialExerciseId: String? {
        #if DEBUG
        value(after: "-uiExercise")
        #else
        nil
        #endif
    }

    /// `-uiOpenRoutine <dayIndex>` (-1 for the routine itself).
    static var openRoutineDayIndex: Int? {
        #if DEBUG
        value(after: "-uiOpenRoutine").flatMap(Int.init)
        #else
        nil
        #endif
    }

    /// `-uiOpenSlot <index>` inside the day opened by `-uiOpenRoutine`.
    static var openSlotIndex: Int? {
        #if DEBUG
        value(after: "-uiOpenSlot").flatMap(Int.init)
        #else
        nil
        #endif
    }

    /// `-uiOpenCalibration`: Settings opens AI & calibration.
    static var openCalibration: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-uiOpenCalibration")
        #else
        false
        #endif
    }

    /// `-uiOpenSetSheet <index>`: in the resumed workout, opens the log sheet for that exercise.
    static var openSetSheetExerciseIndex: Int? {
        #if DEBUG
        value(after: "-uiOpenSetSheet").flatMap(Int.init)
        #else
        nil
        #endif
    }

    /// `-uiDemoWorkout active|finished`: on a database without workouts, logs a short demo
    /// workout from the active routine's next day (or a free one). DEBUG builds only.
    static func seedDemoWorkout(_ database: AppDatabase) {
        #if DEBUG
        guard let mode = value(after: "-uiDemoWorkout") else { return }
        let workouts = WorkoutRepository(database: database)
        let routines = RoutineRepository(database: database)
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            defer { semaphore.signal() }
            guard (try? await workouts.history().isEmpty) == true, (try? await workouts.activeSession()) == nil else { return }
            let context = try? await routines.activeContext()
            let start = Date().addingTimeInterval(mode == "finished" ? -86_400 : -1_500)
            var session = WorkoutSession.start(on: .iphone, context: context, now: start)
            session.motionStatus = .off
            let slots = context?.day.slots.prefix(2) ?? []
            let plan: [(String, RoutineSlot?)] = slots.isEmpty
                ? [("barbell_back_squat", nil), ("plank", nil)]
                : slots.map { ($0.exerciseId, $0) }
            var clock = start
            for (index, (exerciseId, slot)) in plan.enumerated() {
                guard let id = try? session.addExercise(performedExerciseId: exerciseId, slot: slot, now: clock) else { continue }
                for setNumber in 0..<(index == 0 ? 3 : 1) {
                    clock = clock.addingTimeInterval(150)
                    let load = SetLoad(value: 60 + Double(setNumber) * 2.5, unit: .kg, semantics: .totalExternal)
                    let entry = exerciseId == "plank" ? SetEntry(durationSeconds: 45) : SetEntry(repCount: 8 - setNumber, load: load)
                    _ = try? session.logSet(exercise: id, entry: entry, restSeconds: 120, now: clock)
                }
            }
            if mode == "finished" {
                try? session.finish(now: clock.addingTimeInterval(120))
                try? await workouts.complete(session)
            } else {
                try? await workouts.start(session)
            }
        }
        semaphore.wait()
        #endif
    }

    /// `-uiDemoRoutine <templateId>`: on an empty database, creates that template and makes it active.
    static func seedDemoRoutine(_ database: AppDatabase) {
        #if DEBUG
        guard let templateId = value(after: "-uiDemoRoutine"),
              let template = try? RoutineTemplate.bundled().first(where: { $0.templateId == templateId }) else { return }
        let repository = RoutineRepository(database: database)
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached {
            if (try? await repository.routines().isEmpty) == true,
               let routine = try? await repository.create(from: template) {
                try? await repository.setActive(id: routine.id)
            }
            semaphore.signal()
        }
        semaphore.wait()
        #endif
    }

    private static func value(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}

/// Shown only if the database cannot be opened. Data on disk is left untouched.
struct DatabaseErrorView: View {
    let error: any Error

    var body: some View {
        EmptyStateView(
            systemImage: "exclamationmark.triangle",
            title: "Can't open your data",
            message: "FitTrack couldn't open its database. Nothing was deleted. Restart the app. Don't delete the app: that would erase your data.\n\n\(error.localizedDescription)"
        )
        .background(DSColor.background)
    }
}

#Preview {
    RootView()
        .repositories(PreviewData.database)
        .environment(WorkoutCenter(repository: WorkoutRepository(database: PreviewData.database)))
        .environment(PhoneSyncService(
            inbox: SyncInbox(workouts: WorkoutRepository(database: PreviewData.database), chunks: AppStartup.chunkStore(PreviewData.database)),
            routines: RoutineRepository(database: PreviewData.database),
            catalog: ExerciseCatalogRepository(database: PreviewData.database)))
        .tint(DSColor.accent)
}
