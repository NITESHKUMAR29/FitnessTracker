import Foundation
import DomainModels

// Watch ↔ iPhone sync contract (PRD §10.4 steps 6–7, §17.1).
// Transport-neutral: the apps put these into WatchConnectivity dictionaries.
//
//  Watch → iPhone  `.session`  latest snapshot of a workout   (transferUserInfo)
//  Watch → iPhone  `.chunk`    chunk metadata, payload as file (transferFile)
//  iPhone → Watch  `.ack`      what the iPhone has committed   (transferUserInfo)
//  iPhone → Watch  `.context`  preferences + next routine day  (applicationContext)

public enum SyncKind: String, Codable, Sendable {
    case session, chunk, ack, context
}

public enum SyncError: Error, Equatable, Sendable {
    case malformed
    case unsupportedVersion(Int)
}

/// Encodes a payload into a property-list-safe dictionary: `["v", "kind", "body"]`.
public enum SyncEnvelope {
    public static let version = 1

    public static func encode<T: Encodable>(_ kind: SyncKind, _ body: T) throws -> [String: Any] {
        ["v": version, "kind": kind.rawValue, "body": try encoder.encode(body)]
    }

    public static func kind(of dictionary: [String: Any]) throws -> SyncKind {
        guard let version = dictionary["v"] as? Int else { throw SyncError.malformed }
        guard version == Self.version else { throw SyncError.unsupportedVersion(version) }
        guard let raw = dictionary["kind"] as? String, let kind = SyncKind(rawValue: raw) else { throw SyncError.malformed }
        return kind
    }

    public static func decode<T: Decodable>(_ type: T.Type, from dictionary: [String: Any]) throws -> T {
        _ = try kind(of: dictionary)
        guard let body = dictionary["body"] as? Data else { throw SyncError.malformed }
        return try decoder.decode(type, from: body)
    }

    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Watch → iPhone: one workout snapshot.
public struct SessionSnapshotMessage: Codable, Sendable, Equatable {
    public var sessionId: UUID
    public var revision: Int
    /// JSON-encoded `WorkoutSession`.
    public var payload: Data

    public init(sessionId: UUID, revision: Int, payload: Data) {
        self.sessionId = sessionId
        self.revision = revision
        self.payload = payload
    }
}

/// iPhone → Watch: items committed to the iPhone database. Safe to repeat.
public struct SyncAck: Codable, Sendable, Equatable {
    public struct SessionRevision: Codable, Sendable, Equatable, Hashable {
        public var sessionId: UUID
        public var revision: Int
        public init(sessionId: UUID, revision: Int) {
            self.sessionId = sessionId
            self.revision = revision
        }
    }

    public var chunkIds: [UUID]
    public var sessions: [SessionRevision]

    public init(chunkIds: [UUID] = [], sessions: [SessionRevision] = []) {
        self.chunkIds = chunkIds
        self.sessions = sessions
    }

    public var isEmpty: Bool { chunkIds.isEmpty && sessions.isEmpty }
}

/// iPhone → Watch: what the Watch needs to log like the iPhone does.
public struct WatchContext: Codable, Sendable, Equatable {
    public var weightUnit: WeightUnit
    public var defaultRestSeconds: Int
    public var dominantHand: Hand?
    public var watchWrist: Hand?
    public var learningState: LearningState
    /// The active routine's next planned day, if any.
    public var routineId: String?
    public var routineName: String?
    public var day: RoutineDay?
    /// Last logged set per exercise id, for "Last used" prefill on the Watch.
    public var lastUsed: [String: SetEntry]
    /// Custom exercises the planned day refers to (built-ins ship with the Watch).
    public var customExercises: [Exercise]
    public var updatedAt: Date

    public init(
        weightUnit: WeightUnit = .kg,
        defaultRestSeconds: Int = RestDuration.default,
        dominantHand: Hand? = nil,
        watchWrist: Hand? = nil,
        learningState: LearningState = .calibration,
        routineId: String? = nil,
        routineName: String? = nil,
        day: RoutineDay? = nil,
        lastUsed: [String: SetEntry] = [:],
        customExercises: [Exercise] = [],
        updatedAt: Date = .now
    ) {
        self.weightUnit = weightUnit
        self.defaultRestSeconds = defaultRestSeconds
        self.dominantHand = dominantHand
        self.watchWrist = watchWrist
        self.learningState = learningState
        self.routineId = routineId
        self.routineName = routineName
        self.day = day
        self.lastUsed = lastUsed
        self.customExercises = customExercises
        self.updatedAt = updatedAt
    }

    public var routineContext: RoutineContext? {
        guard let routineId, let routineName, let day else { return nil }
        return RoutineContext(routineId: routineId, routineName: routineName, day: day)
    }
}

extension DurableQueue {
    /// Everything still waiting for an acknowledgement, for (re)sending after a reconnect.
    public func outbox() throws -> (snapshots: [SessionSnapshotMessage], chunks: [ChunkMetadata]) {
        let snapshots = try snapshots().map {
            SessionSnapshotMessage(sessionId: $0.sessionId, revision: $0.revision, payload: $0.payload)
        }
        return (snapshots, try pendingChunks())
    }

    /// Applies an acknowledgement. Snapshots of `keepingSession` (the workout still running)
    /// stay on disk for crash recovery even when acknowledged.
    public func apply(_ ack: SyncAck, keepingSession: UUID?) throws {
        try acknowledgeChunks(ack.chunkIds)
        for session in ack.sessions where session.sessionId != keepingSession {
            try acknowledgeSnapshot(sessionId: session.sessionId, revision: session.revision)
        }
    }
}
