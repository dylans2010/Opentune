import Foundation
import AEFoundation

/// Fixed-bucket latency histogram for render callback durations.
///
/// Buckets are linear at 16 µs resolution up to 1 ms and then exponential, which is where
/// render-time outliers actually live. Percentiles interpolate inside the containing bucket; they
/// are estimates with at most one bucket width of error, never invented measurements.
public struct AELatencyHistogram: Codable, Sendable, Hashable {
    /// Inclusive upper bounds in microseconds. The final bucket is open-ended.
    public static let defaultUpperBounds: [Double] = {
        var bounds: [Double] = []
        for index in 1...64 { bounds.append(Double(index) * 16) }
        bounds.append(contentsOf: [2_048, 4_096, 8_192, 16_384, 32_768, 65_536])
        return bounds
    }()

    public let upperBounds: [Double]
    public private(set) var counts: [Int]
    public private(set) var totalCount: Int
    public private(set) var maximumObserved: Double
    public private(set) var minimumObserved: Double
    public private(set) var sum: Double

    public init(upperBounds: [Double] = AELatencyHistogram.defaultUpperBounds) {
        var sanitized = upperBounds.filter { $0.isFinite && $0 > 0 }.sorted()
        if sanitized.isEmpty { sanitized = AELatencyHistogram.defaultUpperBounds }
        self.upperBounds = sanitized
        counts = Array(repeating: 0, count: sanitized.count + 1)
        totalCount = 0
        maximumObserved = 0
        minimumObserved = 0
        sum = 0
    }

    public mutating func record(_ microseconds: Double) {
        guard microseconds.isFinite, microseconds >= 0 else { return }
        let bucket = bucketIndex(for: microseconds)
        counts[bucket] += 1
        totalCount += 1
        sum += microseconds
        maximumObserved = max(maximumObserved, microseconds)
        minimumObserved = totalCount == 1 ? microseconds : min(minimumObserved, microseconds)
    }

    public mutating func reset() {
        counts = Array(repeating: 0, count: upperBounds.count + 1)
        totalCount = 0
        maximumObserved = 0
        minimumObserved = 0
        sum = 0
    }

    public var mean: Double? {
        totalCount > 0 ? sum / Double(totalCount) : nil
    }

    /// The percentile in microseconds, or `nil` when nothing was recorded.
    public func percentile(_ fraction: Double) -> Double? {
        guard totalCount > 0 else { return nil }
        let clamped = min(max(fraction, 0), 1)
        let rank = clamped * Double(totalCount)
        // Nearest-rank semantics: rank 0 still returns the smallest observed value.
        let target = max(1, Int(rank.rounded(.up)))
        var cumulative = 0
        for (index, count) in counts.enumerated() {
            cumulative += count
            guard target <= cumulative else { continue }
            let countBefore = cumulative - count
            let lower = index == 0 ? 0 : upperBounds[index - 1]
            let upper = index < upperBounds.count ? upperBounds[index] : max(upperBounds.last ?? 0, maximumObserved)
            let span = max(upper - lower, 0.000_1)
            let within = count > 0 ? Double(target - countBefore) / Double(count) : 0
            let estimate = lower + span * min(max(within, 0), 1)
            return min(max(estimate, minimumObserved), maximumObserved)
        }
        return maximumObserved
    }

    /// A compact, human-readable summary for diagnostics.
    public func summary() -> String {
        guard totalCount > 0 else { return "no render samples" }
        let p50 = percentile(0.50).map { String(format: "%.0f", $0) } ?? "—"
        let p95 = percentile(0.95).map { String(format: "%.0f", $0) } ?? "—"
        let p99 = percentile(0.99).map { String(format: "%.0f", $0) } ?? "—"
        return "n=\(totalCount) p50=\(p50)µs p95=\(p95)µs p99=\(p99)µs max=\(String(format: "%.0f", maximumObserved))µs"
    }

    private func bucketIndex(for value: Double) -> Int {
        var low = 0
        var high = upperBounds.count
        while low < high {
            let mid = (low + high) / 2
            if value <= upperBounds[mid] {
                high = mid
            } else {
                low = mid + 1
            }
        }
        return low
    }
}
