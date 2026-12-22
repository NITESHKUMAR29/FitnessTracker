import Foundation
import CryptoKit
import DomainModels

/// Static facts about the recording device, attached to every chunk (PRD §10.5).
public struct SensorDeviceInfo: Sendable, Equatable, Codable {
    /// Pseudonymous id generated on the Watch once; not a hardware identifier.
    public var watchDeviceId: String
    public var watchModel: String
    public var watchOSVersion: String
    public var wristSide: Hand?
    public var dominantHand: Hand?

    public init(watchDeviceId: String, watchModel: String, watchOSVersion: String, wristSide: Hand?, dominantHand: Hand?) {
        self.watchDeviceId = watchDeviceId
        self.watchModel = watchModel
        self.watchOSVersion = watchOSVersion
        self.wristSide = wristSide
        self.dominantHand = dominantHand
    }
}

/// Metadata record for one sensor chunk (PRD §10.5). The payload lives in a separate file.
public struct ChunkMetadata: Sendable, Equatable, Codable, Identifiable {
    public static let currentSchemaVersion = 1
    /// Delivered Core Motion timestamps: seconds since boot, monotonic, as Float64.
    public static let timeBase = "monotonic_seconds_since_boot"

    public var schemaVersion: Int
    public var sessionId: UUID
    public var chunkId: UUID
    /// 0-based order of the chunk within its session.
    public var chunkIndex: Int
    public var device: SensorDeviceInfo
    public var samplingTargetHz: Double
    public var channels: [String]
    public var timeBase: String
    public var wallClockStart: Date
    public var startTimestamp: Double
    public var endTimestamp: Double
    public var stats: SamplingStats
    public var encoding: String
    public var payloadFile: String
    public var byteCount: Int
    public var sha256: String

    public var id: UUID { chunkId }
    public var sampleCount: Int { stats.sampleCount }
    public var actualRateHz: Double { stats.actualRateHz }
    public var gapCount: Int { stats.gapCount }

    public init(
        schemaVersion: Int = ChunkMetadata.currentSchemaVersion,
        sessionId: UUID,
        chunkId: UUID,
        chunkIndex: Int,
        device: SensorDeviceInfo,
        samplingTargetHz: Double,
        channels: [String] = MotionSample.channels,
        timeBase: String = ChunkMetadata.timeBase,
        wallClockStart: Date,
        startTimestamp: Double,
        endTimestamp: Double,
        stats: SamplingStats,
        encoding: String = ChunkCodec.encoding,
        payloadFile: String,
        byteCount: Int,
        sha256: String
    ) {
        self.schemaVersion = schemaVersion
        self.sessionId = sessionId
        self.chunkId = chunkId
        self.chunkIndex = chunkIndex
        self.device = device
        self.samplingTargetHz = samplingTargetHz
        self.channels = channels
        self.timeBase = timeBase
        self.wallClockStart = wallClockStart
        self.startTimestamp = startTimestamp
        self.endTimestamp = endTimestamp
        self.stats = stats
        self.encoding = encoding
        self.payloadFile = payloadFile
        self.byteCount = byteCount
        self.sha256 = sha256
    }

    public var window: SensorWindow { SensorWindow(id: chunkId, start: startTimestamp, end: endTimestamp) }

    /// Whether this chunk overlaps the monotonic time range of a set.
    public func overlaps(start: Double, end: Double) -> Bool {
        startTimestamp <= end && endTimestamp >= start
    }
}

/// A finished chunk: metadata plus the encoded payload bytes.
public struct SensorChunk: Sendable, Equatable {
    public var metadata: ChunkMetadata
    public var payload: Data
}

public enum ChunkCodecError: Error, Equatable {
    case badMagic
    case unsupportedVersion(Int)
    case wrongChannelCount(Int)
    case truncated
    case decompressionFailed
    case checksumMismatch
}

/// Binary chunk payload.
///
/// Layout before compression, little-endian:
/// `"FTMC"` · UInt16 version · UInt16 scalars per sample · UInt32 sample count ·
/// then per sample: Float64 timestamp + `scalarCount` × Float32.
/// The whole buffer is then compressed as a raw DEFLATE stream (RFC 1951), which Python's
/// standard `zlib.decompress(data, -15)` reads without extra packages.
public enum ChunkCodec {
    public static let encoding = "ftmc1+deflate"
    static let magic: [UInt8] = Array("FTMC".utf8)
    static let version: UInt16 = 1
    static let headerSize = 12

    public static func encode(_ samples: [MotionSample]) throws -> Data {
        var raw = Data(capacity: headerSize + samples.count * (8 + 4 * MotionSample.scalarCount))
        raw.append(contentsOf: magic)
        raw.appendLE(version)
        raw.appendLE(UInt16(MotionSample.scalarCount))
        raw.appendLE(UInt32(samples.count))
        for sample in samples {
            raw.appendLE(sample.timestamp.bitPattern)
            for value in sample.scalars { raw.appendLE(value.bitPattern) }
        }
        return try (raw as NSData).compressed(using: .zlib) as Data
    }

    public static func decode(_ payload: Data) throws -> [MotionSample] {
        guard let raw = try? (payload as NSData).decompressed(using: .zlib) as Data else {
            throw ChunkCodecError.decompressionFailed
        }
        var reader = LittleEndianReader(data: raw)
        guard try reader.bytes(4) == magic else { throw ChunkCodecError.badMagic }
        let version = try reader.read(UInt16.self)
        guard version == Self.version else { throw ChunkCodecError.unsupportedVersion(Int(version)) }
        let scalars = Int(try reader.read(UInt16.self))
        guard scalars == MotionSample.scalarCount else { throw ChunkCodecError.wrongChannelCount(scalars) }
        let count = Int(try reader.read(UInt32.self))
        var samples: [MotionSample] = []
        samples.reserveCapacity(count)
        for _ in 0..<count {
            let t = Double(bitPattern: try reader.read(UInt64.self))
            var values = [Float]()
            values.reserveCapacity(scalars)
            for _ in 0..<scalars { values.append(Float(bitPattern: try reader.read(UInt32.self))) }
            samples.append(MotionSample(timestamp: t, scalars: values))
        }
        guard reader.isAtEnd else { throw ChunkCodecError.truncated }
        return samples
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

struct LittleEndianReader {
    let data: Data
    var offset = 0

    var isAtEnd: Bool { offset == data.count }

    mutating func bytes(_ n: Int) throws -> [UInt8] {
        guard offset + n <= data.count else { throw ChunkCodecError.truncated }
        let start = data.startIndex + offset
        defer { offset += n }
        return Array(data[start..<start + n])
    }

    mutating func read<T: FixedWidthInteger>(_: T.Type) throws -> T {
        let raw = try bytes(MemoryLayout<T>.size)
        var value: T = 0
        for (i, byte) in raw.enumerated() { value |= T(byte) << (8 * i) }
        return value
    }
}
