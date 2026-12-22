import Foundation
import CoreMotion
import SensorCapture

/// Records CMDeviceMotion at the target rate into checksummed chunks (PRD §10.3/§10.4).
///
/// Thread safety: all mutable state is touched only on `queue`, a serial OperationQueue
/// that Core Motion also delivers to. Hence `@unchecked Sendable`.
final class MotionCaptureService: @unchecked Sendable {
    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        queue.name = "fittrack.motion"
        return queue
    }()
    private var recorder: SensorRecorder?
    private var batch: [MotionSample] = []
    private let onChunk: @Sendable (SensorChunk) -> Void

    /// Samples are handed to the recorder in batches to keep per-sample work small.
    private static let batchSize = 25

    init(onChunk: @escaping @Sendable (SensorChunk) -> Void) {
        self.onChunk = onChunk
    }

    /// False on hardware without device motion, including the Watch simulator.
    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    /// Starts (or resumes) capture. The recorder carries the chunk index across pauses.
    func start(recorder: SensorRecorder) -> Bool {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return false }
        queue.addOperation { self.recorder = recorder }
        manager.deviceMotionUpdateInterval = 1.0 / recorder.targetHz
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.batch.append(Self.sample(from: motion))
            if self.batch.count >= Self.batchSize { self.drain() }
        }
        return true
    }

    /// Stops capture, seals the partial chunk, and returns the recorder for a later resume.
    func stop() async -> SensorRecorder? {
        manager.stopDeviceMotionUpdates()
        return await withCheckedContinuation { continuation in
            queue.addOperation {
                self.drain()
                if var recorder = self.recorder, let last = try? recorder.flush() {
                    self.recorder = recorder
                    self.onChunk(last)
                }
                let state = self.recorder
                self.recorder = nil
                continuation.resume(returning: state)
            }
        }
    }

    private func drain() {
        guard var recorder, !batch.isEmpty else { return }
        let chunks = (try? recorder.append(batch)) ?? []
        self.recorder = recorder
        batch.removeAll(keepingCapacity: true)
        chunks.forEach(onChunk)
    }

    /// Uses the sample's own delivered timestamp (seconds since boot), never "now".
    private static func sample(from m: CMDeviceMotion) -> MotionSample {
        let q = m.attitude.quaternion
        return MotionSample(
            timestamp: m.timestamp,
            userAcceleration: Vector3(Float(m.userAcceleration.x), Float(m.userAcceleration.y), Float(m.userAcceleration.z)),
            gravity: Vector3(Float(m.gravity.x), Float(m.gravity.y), Float(m.gravity.z)),
            rotationRate: Vector3(Float(m.rotationRate.x), Float(m.rotationRate.y), Float(m.rotationRate.z)),
            attitude: Quaternion(w: Float(q.w), x: Float(q.x), y: Float(q.y), z: Float(q.z))
        )
    }
}
