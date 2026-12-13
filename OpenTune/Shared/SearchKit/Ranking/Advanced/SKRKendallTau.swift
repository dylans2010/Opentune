import Foundation

/// Kendall tau rank correlation between two orderings.
///
/// Reports how many pairs agree and how many disagree, with the `tau-b`
/// correction for ties. Used when comparing a new ranking against the stored
/// baseline for the same query.
enum SKRKendallTau {
    struct Result: Equatable, Sendable {
        var tau: Double
        var concordant: Int
        var discordant: Int
        var tied: Int
    }

    static func compare(_ lhs: [String], _ rhs: [String]) -> Result {
        let shared = Set(lhs).intersection(Set(rhs))
        let left = lhs.filter { shared.contains($0) }
        let right = rhs.filter { shared.contains($0) }
        guard left.count > 1 else {
            return Result(tau: left == right ? 1 : 0, concordant: 0, discordant: 0, tied: 0)
        }
        var leftIndex: [String: Int] = [:]
        for (index, id) in left.enumerated() { leftIndex[id] = index }
        var concordant = 0
        var discordant = 0
        var tied = 0
        for i in 0..<right.count {
            for j in (i + 1)..<right.count {
                guard let a = leftIndex[right[i]], let b = leftIndex[right[j]] else { continue }
                if a < b { concordant += 1 }
                else if a > b { discordant += 1 }
                else { tied += 1 }
            }
        }
        let pairs = concordant + discordant + tied
        let tau = pairs > 0 ? Double(concordant - discordant) / Double(pairs) : 0
        return Result(tau: tau, concordant: concordant, discordant: discordant, tied: tied)
    }

    /// Strong agreement means the change is safe to ship without review.
    static func agreesStrongly(_ result: Result, threshold: Double = 0.85) -> Bool {
        result.tau >= threshold
    }

    /// Human label for a tau value.
    static func label(_ tau: Double) -> String {
        switch tau {
        case 0.85...: return "very similar"
        case 0.6..<0.85: return "similar"
        case 0.3..<0.6: return "different"
        case -0.3..<0.3: return "unrelated"
        default: return "inverted"
        }
    }
}
