import Foundation

/// Quality numbers for a run of delivered sample timestamps (PRD §10.3, §10.5).
public struct SamplingStats: Sendable, Equatable, Codable {
    public var sampleCount: Int
    public var durationSeconds: Double
    /// Delivered rate: intervals / duration. 0 when fewer than two samples.
    public var actualRateHz: Double
    /// Intervals longer than `gapFactor` × the target interval.
    public var gapCount: Int
    public var maxIntervalSeconds: Double

    public static let gapFactor = 1.5

    public init(sampleCount: Int, durationSeconds: Double, actualRateHz: Double, gapCount: Int, maxIntervalSeconds: Double) {
        self.sampleCount = sampleCount
        self.durationSeconds = durationSeconds
        self.actualRateHz = actualRateHz
        self.gapCount = gapCount
        self.maxIntervalSeconds = maxIntervalSeconds
    }

    /// - Parameters:
    ///   - timestamps: strictly increasing delivered timestamps (seconds).
    ///   - previousTimestamp: last timestamp of the previous chunk, so a gap across a
    ///     chunk boundary is counted once, in the later chunk.
    public static func compute(timestamps: [Double], targetHz: Double, previousTimestamp: Double? = nil) -> SamplingStats {
        let threshold = gapFactor / targetHz
        var gaps = 0
        var maxInterval = 0.0
        var last = previousTimestamp
        for t in timestamps {
            if let last {
                let interval = t - last
                maxInterval = max(maxInterval, interval)
                if interval > threshold { gaps += 1 }
            }
            last = t
        }
        let duration = timestamps.count > 1 ? timestamps[timestamps.count - 1] - timestamps[0] : 0
        let rate = duration > 0 ? Double(timestamps.count - 1) / duration : 0
        return SamplingStats(
            sampleCount: timestamps.count,
            durationSeconds: duration,
            actualRateHz: rate,
            gapCount: gaps,
            maxIntervalSeconds: maxInterval
        )
    }
}
