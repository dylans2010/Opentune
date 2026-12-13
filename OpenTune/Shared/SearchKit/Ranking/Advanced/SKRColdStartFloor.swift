import Foundation

/// Guarantees the best-guess head of a list is never empty.
///
/// A cold start has no history, no affinity and often no popularity. Without a
/// floor the ranking collapses to provider order and the first result can be
/// arbitrary. The floor lifts a small, well-typed head of the list so the top
/// is always meaningful, while the sink keeps the change bounded.
enum SKRColdStartFloor {
    struct Config: Sendable {
        var headCount: Int = 3
        var floorScore: Double = 0.35
        var sinkScore: Double = 0.05
        var onlyWhenSparse: Int = 8
    }

    /// Applies the floor to a score array in ranked order.
    static func apply(_ scores: [Double], config: Config = Config()) -> [Double] {
        guard scores.count < config.onlyWhenSparse else { return scores }
        guard !scores.isEmpty else { return scores }
        var adjusted = scores
        let head = min(config.headCount, adjusted.count)
        for index in 0..<head where adjusted[index] < config.floorScore {
            adjusted[index] = config.floorScore
        }
        // Keep the order monotonic: a lifted head must not fall below the tail.
        for index in 1..<adjusted.count where adjusted[index] > adjusted[index - 1] {
            adjusted[index] = max(config.sinkScore, adjusted[index - 1] - 0.001)
        }
        return adjusted
    }

    /// True when a query is in cold start: few candidates and no prior signal.
    static func isColdStart(candidateCount: Int, hasAffinity: Bool, hasHistory: Bool) -> Bool {
        !hasAffinity && !hasHistory && candidateCount > 0 && candidateCount <= 8
    }

    /// A short explanation for the diagnostics page.
    static func reason(candidateCount: Int, hasAffinity: Bool, hasHistory: Bool) -> String? {
        guard isColdStart(candidateCount: candidateCount, hasAffinity: hasAffinity, hasHistory: hasHistory) else { return nil }
        return "cold start: \(candidateCount) candidates, no prior signal"
    }
}
