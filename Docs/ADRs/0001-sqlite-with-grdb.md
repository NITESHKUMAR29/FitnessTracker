# ADR 0001: SQLite through GRDB for the iPhone database

Date: 22 Dec 2026 · Status: accepted (M1)

## Context
PRD §14.1 asks for SQLite as the explicit, migratable store on the iPhone, with one authoritative
persistence layer. Options were GRDB, the raw `sqlite3` C API, or SwiftData.

## Decision
Use [GRDB.swift](https://github.com/groue/GRDB.swift) 7.12.1 (MIT), pinned with `exact:` in
`Packages/FitnessKit/Package.swift`, inside the `Storage` target. The user approved the download.

- `AppDatabase` owns an append-only `DatabaseMigrator`. Never edit a shipped migration; add a new one.
- File: `Application Support/Database/workout.sqlite`, opened as a `DatabasePool` (WAL), foreign keys on.
- Built-in exercises come from `Sources/Storage/Resources/exercise_catalog.json`. `CatalogSeeder` upserts
  them when `catalogVersion` grows; built-ins dropped from the JSON are deactivated, never deleted.
  Custom exercises, favorites and usage are never touched by a catalogue sync.
- The Watch does not link `Storage`; it keeps its own queue (M3/M4).

## Consequences
- One third-party dependency; no network use at runtime.
- SwiftData is not used, so there is no second copy of the data.
- Changing `exercise_catalog.json` requires bumping `catalogVersion`, or installed apps won't pick it up.
