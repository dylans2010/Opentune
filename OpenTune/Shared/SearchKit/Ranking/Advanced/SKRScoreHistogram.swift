import Foundation

/// Buckets a score distribution into fixed-width bins.
///
/// The diagnostics page draws a tiny bar histogram of candidate strength. Fixed
/// bins keep the drawing stable between runs; adaptive bins make the shape
/// visible for a narrow distribution. Both live here so a chart changes its
/// number of bars, never its data source.
enum SKRScoreHistogram {
    struct Bucket: Equatable, Sendable {
        var lower: Double
        var upper: Double
        var count: Int
    }

    /// Fixed bins over `0...1`. The last bin includes its upper bound.
    static func fixed(_ scores: [Double], bins: Int = 10) -> [Bucket] {
        let count = max(1, bins)
        let width = 1.0 / Double(count)
        var counts = Array(repeating: 0, count: count)
        for score in scores {
            let clamped = min(max(score, 0), 0.999_999)
            counts[Int(clamped / width)] += 1
        }
        return (0..<count).map { index in
            Bucket(lower: Double(index) * width, upper: Double(index + 1) * width, count: counts[index])
        }
    }

    /// Adaptive bins between the observed minimum and maximum.
    static func adaptive(_ scores: [Double], bins: Int = 10) -> [Bucket] {
        guard let low = scores.min(), let high = scores.max(), high > low else {
            let only = scores.first ?? 0
            return [Bucket(lower: only, upper: only, count: scores.count)]
        }
        let count = max(1, bins)
        let width = (high - low) / Double(count)
        var counts = Array(repeating: 0, count: count)
        for score in scores {
            let index = min(count - 1, Int((score - low) / width))
            counts[index] += 1
        }
        return (0..<count).map { index in
            Bucket(lower: low + Double(index) * width, upper: low + Double(index + 1) * width, count: counts[index])
        }
    }

    /// The tallest bucket — the typical strength of a candidate set.
    static func peak(_ buckets: [Bucket]) -> Bucket? {
        buckets.max { $0.count < $1.count }
    }

    /// Fraction of candidates in the top quarter of the range.
    static func headShare(_ scores: [Double]) -> Double {
        guard !scores.isEmpty else { return 0 }
        let head = scores.filter { $0 >= 0.75 }.count
        return Double(head) / Double(scores.count)
    }
}
