import Foundation
import GRDB
import DomainModels

/// Library search and filters. Within one facet values are OR-ed, across facets AND-ed.
public struct ExerciseQuery: Hashable, Sendable {
    public var text: String
    public var modalities: Set<Modality>
    /// Matches primary muscles only, so "Chest" doesn't list every triceps move.
    public var muscles: Set<MuscleGroup>
    public var equipment: Set<Equipment>
    public var observability: Set<WristObservability>
    public var favoritesOnly: Bool
    public var recentOnly: Bool
    public var customOnly: Bool

    public init(
        text: String = "",
        modalities: Set<Modality> = [],
        muscles: Set<MuscleGroup> = [],
        equipment: Set<Equipment> = [],
        observability: Set<WristObservability> = [],
        favoritesOnly: Bool = false,
        recentOnly: Bool = false,
        customOnly: Bool = false
    ) {
        self.text = text
        self.modalities = modalities
        self.muscles = muscles
        self.equipment = equipment
        self.observability = observability
        self.favoritesOnly = favoritesOnly
        self.recentOnly = recentOnly
        self.customOnly = customOnly
    }

    public var hasFilters: Bool {
        !modalities.isEmpty || !muscles.isEmpty || !equipment.isEmpty || !observability.isEmpty
            || favoritesOnly || recentOnly || customOnly
    }

    public var isEmpty: Bool { !hasFilters && SearchText.tokens(text).isEmpty }

    public mutating func clearFilters() {
        modalities = []
        muscles = []
        equipment = []
        observability = []
        favoritesOnly = false
        recentOnly = false
        customOnly = false
    }
}

/// An exercise with the user's own state for it.
public struct ExerciseListItem: Hashable, Sendable, Identifiable {
    public var exercise: Exercise
    public var isFavorite: Bool
    public var lastUsedAt: Date?

    public var id: String { exercise.id }
}

public enum ExerciseCatalogError: Error, Equatable, Sendable {
    case invalid([CustomExerciseDraft.Issue])
    case notFound(String)
    case notEditable(String)
}

/// Seeded and custom exercise data, search, filters, favorites and recents (PRD §16 ExerciseCatalogRepository).
public struct ExerciseCatalogRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    // MARK: Reading

    public func search(_ query: ExerciseQuery) async throws -> [ExerciseListItem] {
        try await database.reader.read { db in try Self.search(db, query) }
    }

    /// Re-runs the query whenever any exercise table changes (favorites, custom edits…).
    public func observeSearch(_ query: ExerciseQuery) -> AsyncValueObservation<[ExerciseListItem]> {
        ValueObservation
            .tracking { db in try Self.search(db, query) }
            .removeDuplicates()
            .values(in: database.reader)
    }

    public func item(id: String) async throws -> ExerciseListItem? {
        try await database.reader.read { db in try Self.items(db, ids: [id]).first }
    }

    /// Exercises by ID, including inactive ones (routines may still reference them).
    public func exercises(ids: Set<String>) async throws -> [String: Exercise] {
        try await database.reader.read { db in
            Dictionary(uniqueKeysWithValues: try Self.items(db, ids: Array(ids)).map { ($0.id, $0.exercise) })
        }
    }

    public func observeItem(id: String) -> AsyncValueObservation<ExerciseListItem?> {
        ValueObservation
            .tracking { db in try Self.items(db, ids: [id]).first }
            .removeDuplicates()
            .values(in: database.reader)
    }

    /// Most recently used first.
    public func recent(limit: Int = 10) async throws -> [ExerciseListItem] {
        try await database.reader.read { db in try Self.recent(db, limit: limit) }
    }

    public func observeRecent(limit: Int = 10) -> AsyncValueObservation<[ExerciseListItem]> {
        ValueObservation
            .tracking { db in try Self.recent(db, limit: limit) }
            .removeDuplicates()
            .values(in: database.reader)
    }

    /// Substitutes for an exercise (PRD §6.1): same movement pattern and/or primary muscles,
    /// best match first. Never includes the exercise itself or inactive ones.
    public func similar(to exerciseId: String, limit: Int = 10) async throws -> [ExerciseListItem] {
        try await database.reader.read { db in
            guard let target = try Self.items(db, ids: [exerciseId]).first?.exercise else { return [] }
            let all = try Self.search(db, ExerciseQuery())
            return Array(Self.rankSimilar(all, to: target).prefix(limit))
        }
    }

    static func rankSimilar(_ items: [ExerciseListItem], to target: Exercise) -> [ExerciseListItem] {
        func score(_ other: Exercise) -> Int {
            let patterns = Set(other.movementPattern).intersection(target.movementPattern).count
            let muscles = Set(other.primaryMuscles).intersection(target.primaryMuscles).count
            guard patterns > 0 || muscles > 0 else { return 0 }
            var total = patterns * 3 + muscles * 2
            if other.modality == target.modality { total += 1 }
            if !Set(other.equipment).isDisjoint(with: target.equipment) { total += 1 }
            return total
        }
        return items
            .filter { $0.id != target.id }
            .map { (item: $0, score: score($0.exercise)) }
            .filter { $0.score >= 3 }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.exercise.displayName.localizedStandardCompare(rhs.item.exercise.displayName) == .orderedAscending
            }
            .map(\.item)
    }

    // MARK: Favorites and usage

    public func setFavorite(_ isFavorite: Bool, exerciseId: String, now: Date = Date()) async throws {
        try await database.writer.write { db in
            if isFavorite {
                guard try ExerciseRecord.exists(db, key: exerciseId) else { throw ExerciseCatalogError.notFound(exerciseId) }
                try ExerciseFavoriteRecord(exerciseId: exerciseId, createdAt: now).insert(db, onConflict: .ignore)
            } else {
                _ = try ExerciseFavoriteRecord.deleteOne(db, key: exerciseId)
            }
        }
    }

    /// Records that the exercise was used (opened in the library now; logged in a set from M3).
    public func markUsed(exerciseId: String, at date: Date = Date()) async throws {
        try await database.writer.write { db in
            try Self.markUsed(db, exerciseId: exerciseId, at: date)
        }
    }

    static func markUsed(_ db: Database, exerciseId: String, at date: Date) throws {
        if var usage = try ExerciseUsageRecord.fetchOne(db, key: exerciseId) {
            usage.lastUsedAt = max(usage.lastUsedAt, date)
            usage.useCount += 1
            try usage.update(db)
        } else {
            guard try ExerciseRecord.exists(db, key: exerciseId) else { throw ExerciseCatalogError.notFound(exerciseId) }
            try ExerciseUsageRecord(exerciseId: exerciseId, lastUsedAt: date, useCount: 1).insert(db)
        }
    }

    // MARK: Custom exercises

    /// Creates a private exercise with `source = custom`.
    @discardableResult
    public func createCustom(_ draft: CustomExerciseDraft, now: Date = Date()) async throws -> Exercise {
        try await database.writer.write { db in
            let exercise = draft.makeExercise(id: CustomExerciseDraft.newCustomId())
            try Self.validate(db, draft, excludingId: nil)
            try exercise.save(db, catalogVersion: nil, now: now)
            return exercise
        }
    }

    @discardableResult
    public func updateCustom(id: String, with draft: CustomExerciseDraft, now: Date = Date()) async throws -> Exercise {
        try await database.writer.write { db in
            guard let existing = try ExerciseRecord.fetchOne(db, key: id), existing.isActive else {
                throw ExerciseCatalogError.notFound(id)
            }
            guard existing.isUserEditable, existing.source != .builtin else { throw ExerciseCatalogError.notEditable(id) }
            try Self.validate(db, draft, excludingId: id)
            let exercise = draft.makeExercise(id: id)
            try exercise.save(db, catalogVersion: nil, now: now)
            return exercise
        }
    }

    /// Hides a custom exercise. The row stays so future workout history keeps its name.
    public func deleteCustom(id: String, now: Date = Date()) async throws {
        try await database.writer.write { db in
            guard var existing = try ExerciseRecord.fetchOne(db, key: id) else { throw ExerciseCatalogError.notFound(id) }
            guard existing.isUserEditable, existing.source != .builtin else { throw ExerciseCatalogError.notEditable(id) }
            existing.isActive = false
            existing.updatedAt = now
            try existing.update(db)
            _ = try ExerciseFavoriteRecord.deleteOne(db, key: id)
        }
    }

    /// Validation issues for the form, including duplicate names. Empty means it can be saved.
    public func issues(for draft: CustomExerciseDraft, editingId: String?) async throws -> [CustomExerciseDraft.Issue] {
        try await database.reader.read { db in
            draft.validate() + (try Self.duplicate(db, draft, excludingId: editingId).map { [$0] } ?? [])
        }
    }

    // MARK: - Queries (synchronous, inside a database access)

    static func validate(_ db: Database, _ draft: CustomExerciseDraft, excludingId: String?) throws {
        var issues = draft.validate()
        if let duplicate = try duplicate(db, draft, excludingId: excludingId) { issues.append(duplicate) }
        if !issues.isEmpty { throw ExerciseCatalogError.invalid(issues) }
    }

    /// First active exercise whose name or alias equals the draft's name or one of its aliases.
    static func duplicate(_ db: Database, _ draft: CustomExerciseDraft, excludingId: String?) throws -> CustomExerciseDraft.Issue? {
        let wanted = Set(([draft.trimmedName] + draft.cleanedAliases).map(SearchText.normalize).filter { !$0.isEmpty })
        guard !wanted.isEmpty else { return nil }

        let rows = try Row.fetchAll(db, sql: """
            SELECT e.id, e.displayName AS name, e.displayName AS phrase FROM exercise e WHERE e.isActive
            UNION ALL
            SELECT e.id, e.displayName, a.alias FROM exercise_alias a JOIN exercise e ON e.id = a.exerciseId WHERE e.isActive
            """)
        for row in rows {
            let id: String = row["id"]
            guard id != excludingId else { continue }
            if wanted.contains(SearchText.normalize(row["phrase"])) {
                return .duplicateName(existingId: id, existingName: row["name"])
            }
        }
        return nil
    }

    static func search(_ db: Database, _ query: ExerciseQuery) throws -> [ExerciseListItem] {
        typealias C = ExerciseRecord.Columns
        var request = ExerciseRecord.filter(C.isActive == true)

        let tokens = SearchText.tokens(query.text)
        // Tokens are alphanumeric after normalization, so they hold no LIKE wildcards.
        for token in tokens {
            request = request.filter(C.searchText.like("%\(token)%"))
        }
        if !query.modalities.isEmpty {
            request = request.filter(query.modalities.map(\.rawValue).contains(C.modality))
        }
        if !query.observability.isEmpty {
            request = request.filter(query.observability.map(\.rawValue).contains(C.wristObservability))
        }
        if !query.equipment.isEmpty {
            let values = query.equipment.map(\.rawValue)
            request = request.filter(literal: "id IN (SELECT exerciseId FROM exercise_equipment WHERE equipment IN \(values))")
        }
        if !query.muscles.isEmpty {
            let values = query.muscles.map(\.rawValue)
            request = request.filter(literal: "id IN (SELECT exerciseId FROM exercise_muscle WHERE role = 'primary' AND muscle IN \(values))")
        }
        if query.favoritesOnly {
            request = request.filter(sql: "id IN (SELECT exerciseId FROM exercise_favorite)")
        }
        if query.recentOnly {
            request = request.filter(sql: "id IN (SELECT exerciseId FROM exercise_usage)")
        }
        if query.customOnly {
            request = request.filter(C.source == ExerciseSource.custom.rawValue)
        }

        let items = try assemble(db, records: request.fetchAll(db))
        return rank(items, tokens: tokens)
    }

    static func recent(_ db: Database, limit: Int) throws -> [ExerciseListItem] {
        let ids = try String.fetchAll(db, sql: """
            SELECT u.exerciseId FROM exercise_usage u JOIN exercise e ON e.id = u.exerciseId
            WHERE e.isActive ORDER BY u.lastUsedAt DESC LIMIT ?
            """, arguments: [limit])
        let byId = Dictionary(uniqueKeysWithValues: try items(db, ids: ids).map { ($0.id, $0) })
        return ids.compactMap { byId[$0] }
    }

    static func items(_ db: Database, ids: [String]) throws -> [ExerciseListItem] {
        try assemble(db, records: ExerciseRecord.fetchAll(db, keys: ids))
    }

    /// Loads aliases, equipment, muscles, favorite and usage for the records in four queries.
    static func assemble(_ db: Database, records: [ExerciseRecord]) throws -> [ExerciseListItem] {
        guard !records.isEmpty else { return [] }
        let ids = records.map(\.id)
        let idColumn = Column("exerciseId")

        let aliases = Dictionary(grouping: try ExerciseAliasRecord.filter(ids.contains(idColumn)).order(Column("position")).fetchAll(db), by: \.exerciseId)
        let equipment = Dictionary(grouping: try ExerciseEquipmentRecord.filter(ids.contains(idColumn)).order(Column("position")).fetchAll(db), by: \.exerciseId)
        let muscles = Dictionary(grouping: try ExerciseMuscleRecord.filter(ids.contains(idColumn)).order(Column("position")).fetchAll(db), by: \.exerciseId)
        let favorites = Set(try ExerciseFavoriteRecord.filter(ids.contains(idColumn)).fetchAll(db).map(\.exerciseId))
        let usage = Dictionary(uniqueKeysWithValues: try ExerciseUsageRecord.filter(ids.contains(idColumn)).fetchAll(db).map { ($0.exerciseId, $0.lastUsedAt) })

        return records.map { record in
            let links = muscles[record.id] ?? []
            let exercise = record.exercise(
                aliases: (aliases[record.id] ?? []).map(\.alias),
                equipment: (equipment[record.id] ?? []).map(\.equipment),
                primary: links.filter { $0.role == .primary }.map(\.muscle),
                secondary: links.filter { $0.role == .secondary }.map(\.muscle)
            )
            return ExerciseListItem(exercise: exercise, isFavorite: favorites.contains(record.id), lastUsedAt: usage[record.id])
        }
    }

    /// Exact name, then name prefix, then exact alias / alias prefix, then other matches; A–Z within each.
    static func rank(_ items: [ExerciseListItem], tokens: [String]) -> [ExerciseListItem] {
        let phrase = tokens.joined(separator: " ")
        func score(_ item: ExerciseListItem) -> Int {
            guard !phrase.isEmpty else { return 0 }
            let name = SearchText.normalize(item.exercise.displayName)
            if name == phrase { return 0 }
            if name.hasPrefix(phrase) { return 1 }
            let aliases = item.exercise.aliases.map(SearchText.normalize)
            if aliases.contains(phrase) { return 2 }
            if aliases.contains(where: { $0.hasPrefix(phrase) }) { return 3 }
            if name.split(separator: " ").contains(where: { $0.hasPrefix(tokens[0]) }) { return 4 }
            return 5
        }
        return items
            .map { (item: $0, score: score($0)) }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score < rhs.score }
                return lhs.item.exercise.displayName.localizedStandardCompare(rhs.item.exercise.displayName) == .orderedAscending
            }
            .map(\.item)
    }
}
