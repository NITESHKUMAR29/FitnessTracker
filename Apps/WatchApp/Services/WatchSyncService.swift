import Foundation
import WatchConnectivity
import SensorCapture

/// Watch end of sync: sends snapshots (transferUserInfo) and chunk files (transferFile),
/// receives acknowledgements and the iPhone's context. WatchConnectivity queues transfers
/// while the iPhone is away and delivers them later; anything not acknowledged is resent.
@MainActor
final class WatchSyncService: NSObject {
    var onContext: ((WatchContext) -> Void)?
    var onAck: ((SyncAck) -> Void)?
    var onActivated: (() -> Void)?
    private(set) var isActivated = false

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ snapshot: SessionSnapshotMessage) {
        guard isActivated, let info = try? SyncEnvelope.encode(.session, snapshot) else { return }
        // An older revision of the same workout still in flight is superseded.
        for transfer in WCSession.default.outstandingUserInfoTransfers {
            if let pending = try? SyncEnvelope.decode(SessionSnapshotMessage.self, from: transfer.userInfo),
               pending.sessionId == snapshot.sessionId, pending.revision < snapshot.revision {
                transfer.cancel()
            }
        }
        WCSession.default.transferUserInfo(info)
    }

    func send(_ chunk: ChunkMetadata, file: URL) {
        guard isActivated, let info = try? SyncEnvelope.encode(.chunk, chunk) else { return }
        WCSession.default.transferFile(file, metadata: info)
    }

    /// Resends everything unacknowledged that isn't already queued in WatchConnectivity.
    func resend(snapshots: [SessionSnapshotMessage], chunks: [ChunkMetadata], fileURL: (UUID) -> URL) {
        guard isActivated else { return }
        let session = WCSession.default
        let queuedSnapshots = Set(session.outstandingUserInfoTransfers.compactMap {
            (try? SyncEnvelope.decode(SessionSnapshotMessage.self, from: $0.userInfo)).map { "\($0.sessionId)#\($0.revision)" }
        })
        let queuedChunks = Set(session.outstandingFileTransfers.compactMap {
            $0.file.metadata.flatMap { try? SyncEnvelope.decode(ChunkMetadata.self, from: $0) }?.chunkId
        })
        for snapshot in snapshots where !queuedSnapshots.contains("\(snapshot.sessionId)#\(snapshot.revision)") {
            send(snapshot)
        }
        for chunk in chunks where !queuedChunks.contains(chunk.chunkId) {
            send(chunk, file: fileURL(chunk.chunkId))
        }
    }

    private func didActivate() {
        isActivated = true
        if let context = try? SyncEnvelope.decode(WatchContext.self, from: WCSession.default.receivedApplicationContext) {
            onContext?(context)
        }
        onActivated?()
    }
}

extension WatchSyncService: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.didActivate() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let context = try? SyncEnvelope.decode(WatchContext.self, from: applicationContext) else { return }
        Task { @MainActor in self.onContext?(context) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard (try? SyncEnvelope.kind(of: userInfo)) == .ack,
              let ack = try? SyncEnvelope.decode(SyncAck.self, from: userInfo) else { return }
        Task { @MainActor in self.onAck?(ack) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.onActivated?() } // good moment to resend
    }
}
