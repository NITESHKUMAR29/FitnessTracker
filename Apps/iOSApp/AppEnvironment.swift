import SwiftUI
import Storage

extension EnvironmentValues {
    /// Set once at launch by `FitTrackApp`. Nil only if the database failed to open.
    @Entry var exerciseRepository: ExerciseCatalogRepository?
    @Entry var routineRepository: RoutineRepository?
    @Entry var sensorChunkStore: SensorChunkStore?
}

extension View {
    /// Injects every repository backed by `database`.
    func repositories(_ database: AppDatabase) -> some View {
        environment(\.exerciseRepository, ExerciseCatalogRepository(database: database))
            .environment(\.routineRepository, RoutineRepository(database: database))
            .environment(\.workoutRepository, WorkoutRepository(database: database))
            .environment(\.sensorChunkStore, AppStartup.chunkStore(database))
    }
}

enum AppStartup {
    /// Opens the on-disk database (migrations + built-in catalogue sync).
    static func openDatabase() -> Result<AppDatabase, any Error> {
        Result { try AppDatabase.openOnDisk() }
    }

    static func chunkStore(_ database: AppDatabase) -> SensorChunkStore {
        let directory = (try? SensorChunkStore.defaultDirectory())
            ?? FileManager.default.temporaryDirectory.appending(path: "SensorChunks")
        return SensorChunkStore(database: database, directory: directory)
    }
}

#if DEBUG
enum PreviewData {
    /// In-memory database with the bundled catalogue, for SwiftUI previews only.
    @MainActor static let database: AppDatabase = {
        let database = try! AppDatabase.inMemory()
        try! CatalogSeeder(database: database).syncBundledCatalog()
        return database
    }()

    @MainActor static var repository: ExerciseCatalogRepository { ExerciseCatalogRepository(database: database) }
}
#endif
