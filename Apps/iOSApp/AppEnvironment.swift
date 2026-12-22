import SwiftUI
import Storage

extension EnvironmentValues {
    /// Set once at launch by `FitTrackApp`. Nil only if the database failed to open.
    @Entry var exerciseRepository: ExerciseCatalogRepository?
}

enum AppStartup {
    /// Opens the on-disk database (migrations + built-in catalogue sync).
    static func openDatabase() -> Result<AppDatabase, any Error> {
        Result { try AppDatabase.openOnDisk() }
    }
}

#if DEBUG
enum PreviewData {
    /// In-memory database with the bundled catalogue, for SwiftUI previews only.
    @MainActor static let repository: ExerciseCatalogRepository = {
        let database = try! AppDatabase.inMemory()
        try! CatalogSeeder(database: database).syncBundledCatalog()
        return ExerciseCatalogRepository(database: database)
    }()
}
#endif
