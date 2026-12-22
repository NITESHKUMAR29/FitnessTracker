import Foundation
import Observation
import WatchConnectivity
import DomainModels
import SensorCapture
import Storage

/// iPhone end of Watch sync (PRD §10.4 step 7, §17.2 SensorSyncService).
/// Receives workout snapshots and chunk files, commits them, then acknowledges.
/// Sends the Watch its context: units, rest default, next routine day, last used loads.
@MainActor @Observable
final class PhoneSyncService: NSObject {
    private(set) var isPaired = false
    private(set) var isWatchAppInstalled = false
    private(set) var lastReceivedAt: Date?
    private(set) var receivedChunks = 0
    private(set) var lastError: String?

    @ObservationIgnored private let inbox: SyncInbox
    @ObservationIgnored private let routines: RoutineRepository
    @ObservationIgnored private let catalog: ExerciseCatalogRepository

    init(inbox: SyncInbox, routines: RoutineRepository, catalog: ExerciseCatalogRepository) {
        self.inbox = inbox
        self.routines = routines
        self.catalog = catalog
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Context to the Watch

    /// Sends the latest context. Cheap; call whenever routines, preferences or history change.
    func pushContext() async {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
        do {
            let context = try await buildContext()
            try WCSession.default.updateApplicationContext(SyncEnvelope.encode(.context, context))
        } catch {
            lastError = "Couldn't update the Watch: \(error.localizedDescription)"
        }
    }

    private func buildContext() async throws -> WatchContext {
        let defaults = UserDefaults.standard
        var context = WatchContext(
            weightUnit: defaults.string(forKey: PreferenceKey.weightUnit).flatMap(WeightUnit.init(rawValue:)) ?? .kg,
            defaultRestSeconds: defaults.object(forKey: PreferenceKey.defaultRestSeconds) as? Int ?? RestDuration.default,
            dominantHand: defaults.string(forKey: PreferenceKey.dominantHand).flatMap(Hand.init(rawValue:)),
            watchWrist: defaults.string(forKey: PreferenceKey.watchWrist).flatMap(Hand.init(rawValue:)),
            learningState: defaults.string(forKey: PreferenceKey.learningState).flatMap(LearningState.init(rawValue:)) ?? .calibration
        )
        if let routineContext = try await routines.activeContext() {
            context.routineId = routineContext.routineId
            context.routineName = routineContext.routineName
            context.day = routineContext.day
            let ids = Set(routineContext.candidateExerciseIds)
            for id in ids {
                if let last = try await inbox.workouts.lastLoggedSet(exerciseId: id) { context.lastUsed[id] = last.entry }
            }
            context.customExercises = try await catalog.exercises(ids: ids).values.filter { $0.source == .custom }
        }
        return context
    }

    // MARK: Incoming

    fileprivate func handle(snapshot: SessionSnapshotMessage) async {
        do {
            let ack = try await inbox.receive(snapshot)
            send(SyncAck(sessions: [ack]))
            lastReceivedAt = .now
            if let session = try? SyncEnvelope.decoder.decode(WorkoutSession.self, from: snapshot.payload), session.state == .ended {
                await pushContext() // routine advanced, new "last used" values
            }
        } catch {
            lastError = "Couldn't save a Watch workout: \(error.localizedDescription)"
        }
    }

    fileprivate func handle(chunk metadata: ChunkMetadata, stagedFile: URL) async {
        defer { try? FileManager.default.removeItem(at: stagedFile) }
        do {
            let id = try await inbox.receive(metadata, file: stagedFile)
            send(SyncAck(chunkIds: [id]))
            receivedChunks += 1
            lastReceivedAt = .now
        } catch {
            // No acknowledgement: the Watch keeps the chunk and sends it again later.
            lastError = "Rejected a motion chunk: \(error.localizedDescription)"
        }
    }

    private func send(_ ack: SyncAck) {
        guard !ack.isEmpty, let message = try? SyncEnvelope.encode(.ack, ack) else { return }
        WCSession.default.transferUserInfo(message)
    }

    fileprivate func updateStatus() {
        isPaired = WCSession.default.isPaired
        isWatchAppInstalled = WCSession.default.isWatchAppInstalled
    }

    fileprivate nonisolated var stagingDirectory: URL {
        FileManager.default.temporaryDirectory.appending(path: "IncomingChunks", directoryHint: .isDirectory)
    }
}

extension PhoneSyncService: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        Task { @MainActor in
            self.updateStatus()
            await self.pushContext()
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.updateStatus()
            await self.pushContext()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Switching to another Watch: reactivate for the new one.
        WCSession.default.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard (try? SyncEnvelope.kind(of: userInfo)) == .session,
              let message = try? SyncEnvelope.decode(SessionSnapshotMessage.self, from: userInfo) else { return }
        Task { @MainActor in await self.handle(snapshot: message) }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let info = file.metadata, (try? SyncEnvelope.kind(of: info)) == .chunk,
              let metadata = try? SyncEnvelope.decode(ChunkMetadata.self, from: info) else { return }
        // The system deletes `file.fileURL` when this method returns: move it first.
        let folder = stagingDirectory
        let staged = folder.appending(path: "\(metadata.chunkId.uuidString)-\(UUID().uuidString).ftmc")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: file.fileURL, to: staged)
        } catch {
            return // not acknowledged, so the Watch resends it
        }
        Task { @MainActor in await self.handle(chunk: metadata, stagedFile: staged) }
    }
}
