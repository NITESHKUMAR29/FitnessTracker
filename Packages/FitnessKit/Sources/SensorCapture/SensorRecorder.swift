import Foundation

/// Turns a stream of delivered motion samples into checksummed chunks (PRD §10.3/§10.4).
///
/// Pure value type: the Watch's Core Motion handler feeds it, the queue stores the output.
/// Samples whose timestamp does not increase are dropped and counted, never reordered.
public struct SensorRecorder: Sendable {
    public let sessionId: UUID
    public let device: SensorDeviceInfo
    public let targetHz: Double
    public let chunkSeconds: Double
    /// Pairs a wall-clock instant with the monotonic clock, to derive `wallClockStart`.
    public let referenceDate: Date
    public let referenceUptime: Double

    public private(set) var nextChunkIndex: Int
    public private(set) var acceptedSamples = 0
    public private(set) var droppedSamples = 0
    public private(set) var totalGaps = 0
    private var pending: [MotionSample] = []
    private var lastAccepted: Double?
    private var previousChunkEnd: Double?

    public static let defaultTargetHz = 50.0
    public static let defaultChunkSeconds = 10.0

    public init(
        sessionId: UUID,
        device: SensorDeviceInfo,
        targetHz: Double = SensorRecorder.defaultTargetHz,
        chunkSeconds: Double = SensorRecorder.defaultChunkSeconds,
        referenceDate: Date,
        referenceUptime: Double,
        firstChunkIndex: Int = 0
    ) {
        precondition(targetHz > 0 && chunkSeconds > 0)
        self.sessionId = sessionId
        self.device = device
        self.targetHz = targetHz
        self.chunkSeconds = chunkSeconds
        self.referenceDate = referenceDate
        self.referenceUptime = referenceUptime
        self.nextChunkIndex = firstChunkIndex
    }

    public var bufferedSampleCount: Int { pending.count }
    public var lastTimestamp: Double? { lastAccepted }

    /// Adds samples; returns any chunks that became complete.
    public mutating func append(_ samples: [MotionSample]) throws -> [SensorChunk] {
        var sealed: [SensorChunk] = []
        for sample in samples {
            guard sample.timestamp.isFinite, lastAccepted.map({ sample.timestamp > $0 }) ?? true else {
                droppedSamples += 1
                continue
            }
            if let first = pending.first, sample.timestamp - first.timestamp >= chunkSeconds {
                if let chunk = try seal() { sealed.append(chunk) }
            }
            pending.append(sample)
            lastAccepted = sample.timestamp
            acceptedSamples += 1
        }
        return sealed
    }

    /// Seals whatever is buffered (pause/end). Returns nil when the buffer is empty.
    public mutating func flush() throws -> SensorChunk? {
        try seal()
    }

    /// Wall-clock time for a monotonic timestamp.
    public func wallClock(at timestamp: Double) -> Date {
        referenceDate.addingTimeInterval(timestamp - referenceUptime)
    }

    private mutating func seal() throws -> SensorChunk? {
        guard let first = pending.first, let last = pending.last else { return nil }
        let payload = try ChunkCodec.encode(pending)
        let stats = SamplingStats.compute(
            timestamps: pending.map(\.timestamp),
            targetHz: targetHz,
            previousTimestamp: previousChunkEnd
        )
        let chunkId = UUID()
        let metadata = ChunkMetadata(
            sessionId: sessionId,
            chunkId: chunkId,
            chunkIndex: nextChunkIndex,
            device: device,
            samplingTargetHz: targetHz,
            wallClockStart: wallClock(at: first.timestamp),
            startTimestamp: first.timestamp,
            endTimestamp: last.timestamp,
            stats: stats,
            payloadFile: DurableQueue.payloadPath(for: chunkId),
            byteCount: payload.count,
            sha256: ChunkCodec.sha256Hex(payload)
        )
        nextChunkIndex += 1
        totalGaps += stats.gapCount
        previousChunkEnd = last.timestamp
        pending.removeAll(keepingCapacity: true)
        return SensorChunk(metadata: metadata, payload: payload)
    }
}
