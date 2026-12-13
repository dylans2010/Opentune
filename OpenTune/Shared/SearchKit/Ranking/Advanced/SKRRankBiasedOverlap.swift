import Foundation

/// Rank-biased overlap between two ordered result lists.
///
/// Measures how much two rankings agree while giving more weight to the top
/// of the list. Used by the diagnostics page to compare ranking before and
/// after a change, and by the stability guard to refuse a flip-flopping
/// ordering.
enum SKRRankBiasedOverlap {
    /// Average overlap of lists of different lengths, `0...1`.
    /// `p` is the persistence: 0.9 weights the first ~10 positions heavily.
    static func overlap(_ lhs: [String], _ rhs: [String], p: Double = 0.9) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return lhs.isEmpty && rhs.isEmpty ? 1 : 0 }
        let depth = max(lhs.count, rhs.count)
        var accumulated = 0.0
        var weightSum = 0.0
        var seenL = Set<String>()
        var seenR = Set<String>()
        var weight = 1.0
        let persistence = min(max(p, 0.01), 0.999)
        for index in 0..<depth {
            if index < lhs.count { seenL.insert(lhs[index]) }
            if index < rhs.count { seenR.insert(rhs[index]) }
            let shared = Double(seenL.intersection(seenR).count)
            let overlapAtDepth = shared / Double(min(index + 1, lhs.count) + min(index + 1, rhs.count) - Int(shared))
            accumulated += weight * overlapAtDepth
            weightSum += weight
            weight *= persistence
        }
        return weightSum > 0 ? accumulated / weightSum : 0
    }

    /// Position of the first disagreement, 1-based. `nil` when identical.
    static func firstDivergence(_ lhs: [String], _ rhs: [String]) -> Int? {
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : nil
            let right = index < rhs.count ? rhs[index] : nil
            if left != right { return index + 1 }
        }
        return nil
    }
}
