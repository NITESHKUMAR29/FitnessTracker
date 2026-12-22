import Foundation
import DomainModels
import SensorCapture

/// iPhone side of Watch sync (PRD §10.4 step 7): verify, commit, then acknowledge.
/// Every method is idempotent, so the Watch may resend anything at any time.
public struct SyncInbox: Sendable {
    public let workouts: WorkoutRepository
    public let chunks: SensorChunkStore

    public init(workouts: WorkoutRepository, chunks: SensorChunkStore) {
        self.workouts = workouts
        self.chunks = chunks
    }

    /// Commits a workout snapshot and returns what to acknowledge. Snapshots older than the
    /// stored copy (for example after an edit on the iPhone) are acknowledged but not applied:
    /// once committed, the iPhone is canonical.
    public func receive(_ message: SessionSnapshotMessage) async throws -> SyncAck.SessionRevision {
        let session = try SyncEnvelope.decoder.decode(WorkoutSession.self, from: message.payload)
        guard session.id == message.sessionId else { throw SyncError.malformed }
        let ack = SyncAck.SessionRevision(sessionId: message.sessionId, revision: message.revision)
        // The Watch never changes a workout after it ends, so once the ended copy is committed
        // any later arrival is a duplicate. This also protects iPhone edits from Watch clock skew.
        if try await workouts.session(id: session.id)?.state == .ended {
            return ack
        }
        if session.state == .ended {
            try await workouts.complete(session)
        } else {
            try await workouts.save(session)
        }
        return ack
    }

    /// Stores a chunk file and returns its id to acknowledge. Throws when it fails verification.
    public func receive(_ metadata: ChunkMetadata, file: URL) async throws -> UUID {
        try await chunks.ingest(metadata, file: file)
        return metadata.chunkId
    }
}
