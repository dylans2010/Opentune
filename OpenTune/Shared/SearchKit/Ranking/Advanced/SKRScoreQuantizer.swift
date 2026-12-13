import Foundation

/// Quantises scores into labelled buckets for display and logging.
///
/// Raw floats are meaningless to a person and noisy in a log. The quantiser
/// maps them to a small, fixed vocabulary — "strong", "good", "fair", "weak" —
/// so the diagnostics page can show a distribution and the explainer can say
/// why an item is where it is without exposing numbers.
enum SKRScoreQuantizer {
    enum Bucket: String, CaseIterable, Sendable {
        case strong, good, fair, weak, noise
    }

    /// Default cut points for a `0...1` score.
    static func bucket(_ score: Double) -> Bucket {
        switch score {
        case 0.82...: return .strong
        case 0.64..<0.82: return .good
        case 0.44..<0.64: return .fair
        case 0.2..<0.44: return .weak
        default: return .noise
        }
    }

    /// Counts per bucket, keeping the case order for a stable UI.
    static func distribution(_ scores: [Double]) -> [(bucket: Bucket, count: Int)] {
        var counts: [Bucket: Int] = [:]
        for score in scores { counts[bucket(score), default: 0] += 1 }
        return Bucket.allCases.map { ($0, counts[$0] ?? 0) }
    }

    /// Snaps to the middle of a bucket. Two near-identical scores collapse to
    /// the same value, which stops a list from flickering on tiny changes.
    static func snap(_ score: Double) -> Double {
        switch bucket(score) {
        case .strong: return 0.9
        case .good: return 0.72
        case .fair: return 0.54
        case .weak: return 0.32
        case .noise: return 0.1
        }
    }

    /// True when two scores fall in the same bucket — the UI treats them as
    /// equal strength.
    static func equivalent(_ lhs: Double, _ rhs: Double) -> Bool {
        bucket(lhs) == bucket(rhs)
    }
}
