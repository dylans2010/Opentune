import Foundation

/// Penalises results the listener has already seen often.
///
/// The exposure ledger records how many times an item was shown. A search for
/// a repeated query should not keep returning the same eight items while
/// better fits sit below the fold. The penalty grows with exposure and decays
/// with time since the last impression.
enum SKRNoveltyPenalty {
    struct Exposure: Equatable, Sendable {
        var id: String
        var impressions: Int
        var lastShown: Date?
    }

    /// `0` for never seen, approaching `maxPenalty` for a heavily shown item.
    static func penalty(
        _ exposure: Exposure,
        now: Date = Date(),
        halfLifeHours: Double = 72,
        maxPenalty: Double = 0.25
    ) -> Double {
        guard exposure.impressions > 0 else { return 0 }
        let raw = min(1, Double(exposure.impressions) / 12.0)
        guard let last = exposure.lastShown else { return raw * maxPenalty }
        let hours = max(0, now.timeIntervalSince(last) / 3600)
        let decay = pow(0.5, hours / max(halfLifeHours, 1))
        return raw * maxPenalty * decay
    }

    /// Applies penalties to a score map and returns the adjusted scores.
    static func apply(
        scores: [String: Double],
        exposures: [String: Exposure],
        now: Date = Date()
    ) -> [String: Double] {
        var adjusted = scores
        for (id, value) in scores {
            guard let exposure = exposures[id] else { continue }
            adjusted[id] = max(0, value - penalty(exposure, now: now))
        }
        return adjusted
    }

    /// Items that should be hidden entirely: shown so often that the user has
    /// had plenty of chances to pick them and did not.
    static func exhaustedIDs(_ exposures: [Exposure], threshold: Int = 15) -> Set<String> {
        Set(exposures.filter { $0.impressions >= threshold }.map(\.id))
    }
}
