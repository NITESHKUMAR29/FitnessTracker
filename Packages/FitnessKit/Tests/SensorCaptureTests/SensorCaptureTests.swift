import Foundation
import Testing
import DomainModels
@testable import SensorCapture

/// TEST-ONLY MOCK: synthetic motion stream. Not real sensor data, never used by the apps.
enum MockMotionStream {
    static func samples(count: Int, hz: Double = 50, start: Double = 1000, skipping skipped: Set<Int> = []) -> [MotionSample] {
        (0..<count).filter { !skipped.contains($0) }.map { i in
            let t = start + Double(i) / hz
            let phase = Float(i) * 0.1
            return MotionSample(
                timestamp: t,
                userAcceleration: Vector3(sin(phase), cos(phase), 0.1),
                gravity: Vector3(0, 0, -1),
                rotationRate: Vector3(0.5 * phase, 0, -0.25),
                attitude: Quaternion(w: 1, x: 0, y: 0, z: phase / 100)
            )
        }
    }
}

let mockDevice = SensorDeviceInfo(
    watchDeviceId: "test-device", watchModel: "Watch-Mock", watchOSVersion: "26.0",
    wristSide: .left, dominantHand: .right
)

func makeRecorder(chunkSeconds: Double = 10) -> SensorRecorder {
    SensorRecorder(
        sessionId: UUID(), device: mockDevice, chunkSeconds: chunkSeconds,
        referenceDate: Date(timeIntervalSince1970: 1_800_000_000), referenceUptime: 1000
    )
}

func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "fittrack-queue-\(UUID().uuidString)", directoryHint: .isDirectory)
}

@Suite("Sampling stats")
struct SamplingStatsTests {
    @Test func steadyFiftyHertzHasNoGaps() {
        let stats = SamplingStats.compute(timestamps: MockMotionStream.samples(count: 501).map(\.timestamp), targetHz: 50)
        #expect(stats.sampleCount == 501)
        #expect(abs(stats.durationSeconds - 10) < 1e-9)
        #expect(abs(stats.actualRateHz - 50) < 1e-6)
        #expect(stats.gapCount == 0)
    }

    @Test func missingSamplesCountAsGaps() {
        // Two separate holes: one dropped sample, then three in a row.
        let samples = MockMotionStream.samples(count: 100, skipping: [10, 40, 41, 42])
        let stats = SamplingStats.compute(timestamps: samples.map(\.timestamp), targetHz: 50)
        #expect(stats.gapCount == 2)
        #expect(abs(stats.maxIntervalSeconds - 0.08) < 1e-9)
        #expect(stats.actualRateHz < 50)
    }

    @Test func gapAcrossChunkBoundaryIsCounted() {
        let stats = SamplingStats.compute(timestamps: [10.1, 10.12], targetHz: 50, previousTimestamp: 10.0)
        #expect(stats.gapCount == 1)
    }

    @Test func emptyAndSingleSample() {
        #expect(SamplingStats.compute(timestamps: [], targetHz: 50).actualRateHz == 0)
        #expect(SamplingStats.compute(timestamps: [5], targetHz: 50).sampleCount == 1)
    }
}

@Suite("Chunk codec")
struct ChunkCodecTests {
    @Test func roundTripIsLossless() throws {
        let samples = MockMotionStream.samples(count: 500)
        let payload = try ChunkCodec.encode(samples)
        #expect(try ChunkCodec.decode(payload) == samples)
        // Compressed payload must be smaller than the raw layout.
        #expect(payload.count < 12 + samples.count * 60)
    }

    @Test func timestampsKeepFullPrecision() throws {
        let t = 123_456.789_012_345
        let sample = MotionSample(timestamp: t, userAcceleration: .zero, gravity: .zero, rotationRate: .zero, attitude: .identity)
        #expect(try ChunkCodec.decode(ChunkCodec.encode([sample]))[0].timestamp == t)
    }

    @Test func rejectsGarbage() {
        #expect(throws: ChunkCodecError.self) { try ChunkCodec.decode(Data("not a chunk".utf8)) }
    }

    @Test func checksumIsHexSha256() {
        #expect(ChunkCodec.sha256Hex(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

@Suite("Sensor recorder")
struct SensorRecorderTests {
    @Test func splitsIntoTenSecondChunks() throws {
        var recorder = makeRecorder()
        let chunks = try recorder.append(MockMotionStream.samples(count: 50 * 25)) // 25 s
        #expect(chunks.count == 2)
        #expect(chunks.map(\.metadata.chunkIndex) == [0, 1])
        #expect(chunks.allSatisfy { $0.metadata.sampleCount == 500 })
        #expect(recorder.bufferedSampleCount == 250)
        let last = try #require(try recorder.flush())
        #expect(last.metadata.chunkIndex == 2)
        #expect(last.metadata.sampleCount == 250)
        #expect(try recorder.flush() == nil)
        #expect(recorder.acceptedSamples == 1250)
    }

    @Test func metadataMatchesPayload() throws {
        var recorder = makeRecorder()
        _ = try recorder.append(MockMotionStream.samples(count: 100))
        let chunk = try #require(try recorder.flush())
        let meta = chunk.metadata
        #expect(meta.schemaVersion == 1)
        #expect(meta.sha256 == ChunkCodec.sha256Hex(chunk.payload))
        #expect(meta.byteCount == chunk.payload.count)
        #expect(meta.channels == MotionSample.channels)
        #expect(meta.device.wristSide == .left)
        #expect(meta.startTimestamp == 1000)
        // Reference uptime 1000 ↔ reference date, so the chunk starts exactly at that date.
        #expect(meta.wallClockStart == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(meta.payloadFile == "chunks/\(meta.chunkId.uuidString).ftmc")
        #expect(try ChunkCodec.decode(chunk.payload).count == 100)
    }

    @Test func dropsOutOfOrderAndDuplicateTimestamps() throws {
        var recorder = makeRecorder()
        var samples = MockMotionStream.samples(count: 10)
        samples.insert(samples[3], at: 4)          // duplicate
        samples.append(samples[0])                 // goes back in time
        _ = try recorder.append(samples)
        #expect(recorder.acceptedSamples == 10)
        #expect(recorder.droppedSamples == 2)
    }

    @Test func gapsAreTrackedAcrossChunks() throws {
        var recorder = makeRecorder(chunkSeconds: 1)
        // Hole right where the first chunk ends (samples 50–54 missing).
        let chunks = try recorder.append(MockMotionStream.samples(count: 120, skipping: Set(50...54)))
        #expect(chunks.count == 2)
        #expect(chunks[0].metadata.gapCount == 0)
        #expect(chunks[1].metadata.gapCount == 1)
        #expect(recorder.totalGaps == 1)
    }

    @Test func overlapMatchesSetWindow() throws {
        var recorder = makeRecorder()
        _ = try recorder.append(MockMotionStream.samples(count: 100)) // 1000.00 ... 1001.98
        let meta = try #require(try recorder.flush()).metadata
        #expect(meta.overlaps(start: 1001.5, end: 1010))
        #expect(!meta.overlaps(start: 1002.5, end: 1010))
    }
}

@Suite("Durable queue")
struct DurableQueueTests {
    func chunk(_ count: Int = 100) throws -> SensorChunk {
        var recorder = makeRecorder()
        _ = try recorder.append(MockMotionStream.samples(count: count))
        return try #require(try recorder.flush())
    }

    @Test func enqueueIsIdempotent() async throws {
        let queue = try DurableQueue(directory: temporaryDirectory())
        let c = try chunk()
        #expect(try await queue.enqueue(c))
        #expect(try await !queue.enqueue(c))
        #expect(try await queue.pendingChunks() == [c.metadata])
        #expect(try await queue.payload(for: c.metadata.chunkId) == c.payload)
    }

    @Test func conflictingBytesAreRejected() async throws {
        let queue = try DurableQueue(directory: temporaryDirectory())
        let c = try chunk()
        try await queue.enqueue(c)
        var other = try chunk(50)
        other.metadata.chunkId = c.metadata.chunkId
        await #expect(throws: DurableQueueError.conflictingChunk(c.metadata.chunkId)) { try await queue.enqueue(other) }
    }

    @Test func survivesReopenAndDeletesOnlyOnAck() async throws {
        let dir = temporaryDirectory()
        let a = try chunk(), b = try chunk()
        do {
            let queue = try DurableQueue(directory: dir)
            try await queue.enqueue(a)
            try await queue.enqueue(b)
        }
        let reopened = try DurableQueue(directory: dir)
        #expect(try await reopened.pendingChunks().count == 2)
        try await reopened.acknowledgeChunks([a.metadata.chunkId])
        try await reopened.acknowledgeChunks([a.metadata.chunkId, UUID()]) // repeat + unknown: harmless
        #expect(try await reopened.pendingChunks().map(\.chunkId) == [b.metadata.chunkId])
        #expect(try await reopened.usage().chunkCount == 1)
    }

    @Test func detectsCorruptedPayload() async throws {
        let queue = try DurableQueue(directory: temporaryDirectory())
        let c = try chunk()
        try await queue.enqueue(c)
        try Data("corrupt".utf8).write(to: queue.payloadURL(for: c.metadata.chunkId))
        await #expect(throws: DurableQueueError.checksumMismatch(c.metadata.chunkId)) {
            _ = try await queue.payload(for: c.metadata.chunkId)
        }
    }

    @Test func orphanPayloadsAreRemovedAndNeverListed() async throws {
        let queue = try DurableQueue(directory: temporaryDirectory())
        let orphan = UUID()
        try Data([1, 2, 3]).write(to: queue.payloadURL(for: orphan))
        #expect(try await queue.pendingChunks().isEmpty)
        #expect(try await queue.removeOrphans() == 1)
    }

    @Test func snapshotAckRespectsRevision() async throws {
        let queue = try DurableQueue(directory: temporaryDirectory())
        let session = UUID()
        let r1 = try await queue.saveSnapshot(sessionId: session, payload: Data("v1".utf8))
        let r2 = try await queue.saveSnapshot(sessionId: session, payload: Data("v2".utf8))
        #expect(r2 == r1 + 1)
        // Ack for the older revision must not delete the newer snapshot.
        #expect(try await !queue.acknowledgeSnapshot(sessionId: session, revision: r1))
        #expect(try await queue.snapshot(session).payload == Data("v2".utf8))
        #expect(try await queue.acknowledgeSnapshot(sessionId: session, revision: r2))
        #expect(try await queue.snapshots().isEmpty)
    }
}
