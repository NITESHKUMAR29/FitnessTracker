import SwiftUI
import DesignSystem
import Storage

@main
struct FitTrackApp: App {
    private let database = AppStartup.openDatabase()

    var body: some Scene {
        WindowGroup {
            switch database {
            case .success(let database):
                RootView()
                    .environment(\.exerciseRepository, ExerciseCatalogRepository(database: database))
                    .tint(DSColor.accent)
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

    var body: some View {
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
        .environment(\.exerciseRepository, PreviewData.repository)
        .tint(DSColor.accent)
}
