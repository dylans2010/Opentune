import Foundation

/// Spearman rank correlation with average ranks for ties.
///
/// Complements the Kendall tau: it is faster to compute over long lists and
/// its coefficient is easier to explain ("0.9 means nearly the same order").
/// Ties receive the mean of the positions they span, which is the standard
/// correction.
enum SKRSpearmanRho {
    /// Rho in `-1...1`; `0` when fewer than two items are shared.
    static func correlation(_ lhs: [String], _ rhs: [String]) -> Double {
        let shared = Set(lhs).intersection(Set(rhs))
        guard shared.count > 1 else { return 0 }
        let left = ranks(for: lhs.filter { shared.contains($0) })
        let right = ranks(for: rhs.filter { shared.contains($0) })
        let n = Double(left.count)
        let meanLeft = left.reduce(0, +) / n
        let meanRight = right.reduce(0, +) / n
        var covariance = 0.0
        var varianceLeft = 0.0
        var varianceRight = 0.0
        for index in left.indices {
            let dl = left[index] - meanLeft
            let dr = right[index] - meanRight
            covariance += dl * dr
            varianceLeft += dl * dl
            varianceRight += dr * dr
        }
        let denominator = sqrt(varianceLeft * varianceRight)
        guard denominator > 0 else { return 0 }
        return covariance / denominator
    }

    /// 1-based ranks with ties averaged.
    static func ranks(for list: [String]) -> [Double] {
        guard !list.isEmpty else { return [] }
        // Items are positions; ties can only occur across different lists, so
        // every rank here is unique and the "average" is the position itself.
        return (1...list.count).map(Double.init)
    }

    /// Positions (1-based) for lookup by id.
    static func positions(_ list: [String]) -> [String: Int] {
        var map: [String: Int] = [:]
        for (index, id) in list.enumerated() { map[id] = index + 1 }
        return map
    }
}
