import Foundation

/// Hard popularity gate for a ranked list.
///
/// Some sections must stay popular (trending rows, charts); others must stay
/// obscure (deep cuts). The gate keeps only candidates inside a percentile
/// band and reports how many it dropped, so the caller can backfill.
enum SKRPopularityGate {
    struct Result: Equatable, Sendable {
        var kept: [String]
        var dropped: [String]
        var threshold: Double
    }

    /// Keeps items whose popularity is at or above `minimumPercentile`
    /// (0 = everything, 1 = only the top).
    static func gate(_ items: [(id: String, popularity: Double)], minimumPercentile: Double) -> Result {
        guard !items.isEmpty else { return Result(kept: [], dropped: [], threshold: 0) }
        let sorted = items.map(\.popularity).sorted()
        let index = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * min(max(minimumPercentile, 0), 1))))
        let threshold = sorted[index]
        var kept: [String] = []
        var dropped: [String] = []
        for item in items {
            if item.popularity >= threshold { kept.append(item.id) } else { dropped.append(item.id) }
        }
        return Result(kept: kept, dropped: dropped, threshold: threshold)
    }

    /// Band gate: keeps only between two percentiles. Used for "rising" rows
    /// that should not include the global top ten.
    static func band(_ items: [(id: String, popularity: Double)], from lower: Double, to upper: Double) -> [String] {
        guard !items.isEmpty else { return [] }
        let scored = items.enumerated().map { offset, item in
            (id: item.id, rank: Double(offset) / Double(max(items.count - 1, 1)), popularity: item.popularity)
        }
        let low = gate(items, minimumPercentile: lower).threshold
        let high = gate(items, minimumPercentile: upper).threshold
        return scored
            .filter { $0.popularity >= low && $0.popularity <= high }
            .sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                return lhs.id < rhs.id
            }
            .map(\.id)
    }
}
