import Foundation

/// Sinks items that were shown a lot but never picked.
///
/// A sibling of the novelty penalty with a different signal: impressions alone
/// are not the problem, impressions with no selection are. The ledger reports
/// both, so this type turns them into a multiplicative sink plus a reason the
/// explainer can print.
enum SKRExposurePenalty {
    struct Ledger: Equatable, Sendable {
        var id: String
        var impressions: Int
        var selections: Int
    }

    struct Verdict: Equatable, Sendable {
        var multiplier: Double
        var reason: String?
    }

    /// `multiplier` stays in `sinkFloor...1`; a well-picked item keeps 1.
    static func verdict(_ ledger: Ledger, minimumImpressions: Int = 6, sinkFloor: Double = 0.55) -> Verdict {
        guard ledger.impressions >= minimumImpressions else {
            return Verdict(multiplier: 1, reason: nil)
        }
        guard ledger.selections == 0 else {
            let rate = Double(ledger.selections) / Double(ledger.impressions)
            let lift = min(0.1, rate * 0.2)
            return Verdict(multiplier: 1 + lift, reason: "picked often")
        }
        let severity = min(1, Double(ledger.impressions) / Double(minimumImpressions * 4))
        let multiplier = 1 - (1 - sinkFloor) * severity
        return Verdict(multiplier: multiplier, reason: "shown but never picked")
    }

    /// Applies verdicts to scores.
    static func apply(scores: [String: Double], ledger: [String: Ledger]) -> [String: Double] {
        var adjusted = scores
        for (id, value) in scores {
            guard let record = ledger[id] else { continue }
            adjusted[id] = max(0, value * verdict(record).multiplier)
        }
        return adjusted
    }

    /// IDs with the worst impressions-to-selections ratio, for the diagnostics
    /// page. Ties break on impressions, then id.
    static func worstOffenders(_ ledgers: [Ledger], limit: Int = 5) -> [String] {
        ledgers
            .filter { $0.impressions > 0 && $0.selections == 0 }
            .sorted { lhs, rhs in
                if lhs.impressions != rhs.impressions { return lhs.impressions > rhs.impressions }
                return lhs.id < rhs.id
            }
            .prefix(limit)
            .map(\.id)
    }
}
