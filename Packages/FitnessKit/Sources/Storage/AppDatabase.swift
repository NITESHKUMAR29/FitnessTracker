import Foundation
import GRDB

/// The iPhone's canonical SQLite database (PRD §14.1).
/// Every schema change is a new, append-only migration: never edit a shipped one.
public struct AppDatabase: Sendable {
    public let writer: any DatabaseWriter
    public var reader: any DatabaseReader { writer }

    public init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// File name used by the export in Settings later (PRD §15 manifest uses `database/workout.sqlite`).
    public static let fileName = "workout.sqlite"

    /// Opens (or creates) the on-disk database and brings the built-in catalogue up to date.
    public static func openOnDisk(directory: URL? = nil) throws -> AppDatabase {
        let fileManager = FileManager.default
        let folder = try directory ?? fileManager
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Database", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let pool = try DatabasePool(path: folder.appendingPathComponent(fileName).path, configuration: configuration)
        let database = try AppDatabase(pool)
        try CatalogSeeder(database: database).syncBundledCatalog()
        return database
    }

    /// Empty in-memory database, for tests and previews. Seeds nothing.
    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue(configuration: configuration))
    }

    static var configuration: Configuration {
        var config = Configuration()
        config.foreignKeysEnabled = true
        return config
    }

    static var migrator: DatabaseMigrator {
        // Never set eraseDatabaseOnSchemaChange: this database holds real workout data.
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1_exercise_library") { db in
            try db.create(table: "catalog_state") { t in
                t.primaryKey("id", .integer).check { $0 == 1 }
                t.column("catalogVersion", .integer).notNull()
                t.column("syncedAt", .datetime).notNull()
            }

            try db.create(table: "exercise") { t in
                t.primaryKey("id", .text)
                t.column("schemaVersion", .integer).notNull()
                t.column("displayNameKey", .text).notNull()
                t.column("displayName", .text).notNull()
                t.column("source", .text).notNull()
                t.column("modality", .text).notNull().indexed()
                t.column("movementPattern", .jsonText).notNull()
                t.column("laterality", .text).notNull()
                t.column("trackingMode", .text).notNull()
                t.column("loadSemantics", .text).notNull()
                t.column("wristObservability", .text).notNull()
                t.column("mlClassId", .text)
                t.column("repModelFamily", .text)
                t.column("defaultRestSeconds", .integer)
                t.column("instructions", .text)
                t.column("instructionTags", .jsonText).notNull()
                t.column("isUserEditable", .boolean).notNull()
                t.column("isActive", .boolean).notNull().indexed()
                /// Normalized names + aliases (see `SearchText.index`).
                t.column("searchText", .text).notNull()
                /// Catalogue version that last wrote a built-in row; nil for custom rows.
                t.column("catalogVersion", .integer)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "exercise_alias") { t in
                t.column("exerciseId", .text).notNull().references("exercise", onDelete: .cascade)
                t.column("position", .integer).notNull()
                t.column("alias", .text).notNull()
                t.primaryKey(["exerciseId", "position"])
            }

            try db.create(table: "exercise_equipment") { t in
                t.column("exerciseId", .text).notNull().references("exercise", onDelete: .cascade)
                t.column("equipment", .text).notNull().indexed()
                t.column("position", .integer).notNull()
                t.primaryKey(["exerciseId", "equipment"])
            }

            try db.create(table: "exercise_muscle") { t in
                t.column("exerciseId", .text).notNull().references("exercise", onDelete: .cascade)
                t.column("muscle", .text).notNull()
                t.column("role", .text).notNull().check { ["primary", "secondary"].contains($0) }
                /// Editorial metadata only, never measured physiology (PRD §5.6).
                t.column("emphasisPercent", .integer)
                t.column("position", .integer).notNull()
                t.primaryKey(["exerciseId", "muscle"])
            }
            try db.create(index: "exercise_muscle_on_muscle_role", on: "exercise_muscle", columns: ["muscle", "role"])

            try db.create(table: "exercise_favorite") { t in
                t.primaryKey("exerciseId", .text).references("exercise", onDelete: .cascade)
                t.column("createdAt", .datetime).notNull()
            }

            try db.create(table: "exercise_usage") { t in
                t.primaryKey("exerciseId", .text).references("exercise", onDelete: .cascade)
                t.column("lastUsedAt", .datetime).notNull().indexed()
                t.column("useCount", .integer).notNull()
            }
        }

        migrator.registerMigration("v2_routines") { db in
            try db.create(table: "routine") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("splitType", .text).notNull()
                t.column("schedule", .text).notNull()
                t.column("isActive", .boolean).notNull()
                t.column("isArchived", .boolean).notNull()
                /// Rotation pointer; not a foreign key so deleting a day never blocks.
                t.column("nextDayId", .text)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            // At most one active routine.
            try db.execute(sql: "CREATE UNIQUE INDEX routine_single_active ON routine(isActive) WHERE isActive = 1")

            try db.create(table: "routine_day") { t in
                t.primaryKey("id", .text)
                t.column("routineId", .text).notNull().indexed().references("routine", onDelete: .cascade)
                t.column("position", .integer).notNull()
                t.column("name", .text).notNull()
                t.column("weekday", .integer).check { $0 == nil || ($0 >= 1 && $0 <= 7) }
                t.column("supersetRest", .text).notNull()
                t.column("notes", .text)
            }

            try db.create(table: "routine_slot") { t in
                t.primaryKey("id", .text)
                t.column("dayId", .text).notNull().indexed().references("routine_day", onDelete: .cascade)
                t.column("position", .integer).notNull()
                // Exercises are never hard-deleted, so this never blocks a delete.
                t.column("exerciseId", .text).notNull().indexed().references("exercise")
                t.column("alternatives", .jsonText).notNull()
                t.column("targetSets", .integer).notNull()
                t.column("repMin", .integer)
                t.column("repMax", .integer)
                t.column("targetDurationSeconds", .integer)
                t.column("targetLoadValue", .double)
                t.column("targetLoadUnit", .text)
                t.column("targetLoadSemantics", .text)
                t.column("restSeconds", .integer)
                t.column("tempo", .text)
                t.column("laterality", .text).notNull()
                t.column("repCountMeaning", .text)
                t.column("supersetGroupId", .text)
                t.column("notes", .text)
            }
        }

        migrator.registerMigration("v3_workouts") { db in
            try db.create(table: "workout_session") { t in
                t.primaryKey("id", .text)
                t.column("schemaVersion", .integer).notNull()
                t.column("sourceDevice", .text).notNull()
                t.column("startedAt", .datetime).notNull().indexed()
                t.column("endedAt", .datetime)
                t.column("startUptime", .double)
                t.column("state", .text).notNull().indexed()
                // Routine references are plain text: routine edits replace days and slots,
                // and deleting a routine must never touch workout history.
                t.column("routineId", .text)
                t.column("routineName", .text)
                t.column("dayId", .text)
                t.column("dayName", .text)
                t.column("learningState", .text).notNull()
                t.column("motionStatus", .text).notNull()
                t.column("pauses", .jsonText).notNull()
                t.column("activeSet", .jsonText)
                t.column("restTimer", .jsonText)
                t.column("notes", .text)
                t.column("updatedAt", .datetime).notNull()
            }

            try db.create(table: "workout_exercise") { t in
                t.primaryKey("id", .text)
                t.column("sessionId", .text).notNull().indexed().references("workout_session", onDelete: .cascade)
                t.column("orderIndex", .integer).notNull()
                // No foreign keys: history must survive catalogue and routine changes.
                t.column("plannedExerciseId", .text)
                t.column("performedExerciseId", .text).notNull().indexed()
                t.column("slotId", .text)
                t.column("provenance", .text).notNull()
                t.column("supersetGroupId", .text)
                t.column("notes", .text)
            }

            try db.create(table: "workout_set") { t in
                t.primaryKey("id", .text)
                t.column("workoutExerciseId", .text).notNull().indexed().references("workout_exercise", onDelete: .cascade)
                t.column("setIndex", .integer).notNull()
                t.column("startedAt", .datetime)
                t.column("endedAt", .datetime).notNull()
                t.column("startOffsetMs", .integer)
                t.column("endOffsetMs", .integer)
                t.column("repCount", .integer)
                t.column("repCountSource", .text)
                t.column("repCountMeaning", .text)
                t.column("durationSeconds", .integer)
                t.column("loadValue", .double)
                t.column("loadUnit", .text)
                t.column("loadSemantics", .text)
                t.column("loadProvenance", .text)
                t.column("side", .text).notNull()
                t.column("completion", .text).notNull()
                t.column("isWarmup", .boolean).notNull()
                t.column("notes", .text)
                t.column("sensorChunkIds", .jsonText).notNull()
            }
        }

        migrator.registerMigration("v4_sensor_chunks") { db in
            // Raw motion chunks received from the Watch. Payloads live in files; this is the index.
            // No foreign key to workout_session: a chunk may arrive before its workout snapshot.
            try db.create(table: "sensor_chunk") { t in
                t.primaryKey("chunkId", .text)
                t.column("sessionId", .text).notNull().indexed()
                t.column("chunkIndex", .integer).notNull()
                t.column("startTimestamp", .double).notNull()
                t.column("endTimestamp", .double).notNull()
                t.column("sampleCount", .integer).notNull()
                t.column("actualRateHz", .double).notNull()
                t.column("gapCount", .integer).notNull()
                t.column("byteCount", .integer).notNull()
                t.column("sha256", .text).notNull()
                t.column("relativePath", .text).notNull()
                t.column("metadata", .jsonText).notNull()
                t.column("receivedAt", .datetime).notNull()
            }
        }

        migrator.registerMigration("v5_calibration_review") { db in
            try db.alter(table: "workout_set") { t in
                t.add(column: "labelStatus", .text).notNull().defaults(to: "confirmed")
            }
            try db.alter(table: "workout_session") { t in
                t.add(column: "excludedFromCalibration", .boolean).notNull().defaults(to: false)
            }
            // One row per labeled set, with its sensor window on the Watch's monotonic clock
            // (same time base as sensor_chunk.startTimestamp). For model research (M6).
            try db.execute(sql: """
                CREATE VIEW training_label AS
                SELECT s.id AS setId,
                       e.performedExerciseId AS exerciseId,
                       e.plannedExerciseId,
                       w.id AS sessionId,
                       w.startedAt AS sessionStartedAt,
                       w.startUptime + s.startOffsetMs / 1000.0 AS windowStart,
                       w.startUptime + s.endOffsetMs / 1000.0 AS windowEnd,
                       s.repCount, s.repCountMeaning, s.durationSeconds, s.side,
                       s.loadValue, s.loadUnit, s.loadSemantics,
                       s.isWarmup, s.completion, s.labelStatus, s.sensorChunkIds,
                       w.excludedFromCalibration
                FROM workout_set s
                JOIN workout_exercise e ON e.id = s.workoutExerciseId
                JOIN workout_session w ON w.id = e.sessionId
                WHERE w.state = 'ended' AND w.sourceDevice = 'watch'
                """)
        }

        return migrator
    }
}
