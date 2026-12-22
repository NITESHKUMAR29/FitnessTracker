import Foundation
import GRDB
import DomainModels
import Catalog

/// Brings built-in exercises in the database up to the bundled catalogue version.
/// Custom exercises, favorites and usage are never touched.
public struct CatalogSeeder: Sendable {
    let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    public enum Outcome: Equatable, Sendable {
        case alreadyCurrent(version: Int)
        case synced(from: Int?, to: Int, upserted: Int, deactivated: Int)
    }

    public func syncBundledCatalog() throws {
        _ = try sync(ExerciseCatalogSeed.bundled())
    }

    /// Applies `seed` if it is newer than what is stored. Built-in rows missing from the
    /// seed are deactivated, not deleted, so past workouts keep their exercise.
    @discardableResult
    public func sync(_ seed: ExerciseCatalogSeed, now: Date = Date()) throws -> Outcome {
        try database.writer.write { db in
            let stored = try CatalogStateRecord.fetchOne(db, key: 1)
            if let stored, stored.catalogVersion >= seed.catalogVersion {
                return .alreadyCurrent(version: stored.catalogVersion)
            }

            for exercise in seed.exercises {
                try exercise.save(db, catalogVersion: seed.catalogVersion, now: now)
            }

            let seedIds = seed.exercises.map(\.id)
            let deactivated = try ExerciseRecord
                .filter(ExerciseRecord.Columns.source == ExerciseSource.builtin.rawValue)
                .filter(ExerciseRecord.Columns.isActive == true)
                .filter(!seedIds.contains(ExerciseRecord.Columns.id))
                .updateAll(db, ExerciseRecord.Columns.isActive.set(to: false), Column("updatedAt").set(to: now))

            try CatalogStateRecord(catalogVersion: seed.catalogVersion, syncedAt: now).upsert(db)
            return .synced(from: stored?.catalogVersion, to: seed.catalogVersion, upserted: seed.exercises.count, deactivated: deactivated)
        }
    }
}
