import Foundation

/// Keeps a ranking stable across small score changes.
///
/// Typing one more letter often produces nearly the same scores. Replacing the
/// list on every keystroke makes rows jump under the finger. This type keeps
/// the previous order unless a change is real (a larger score gap than the
/// hysteresis band, or a new top item).
enum SKRRankStabilizer {
    struct Snapshot: Equatable, Sendable {
        var ids: [String]
        var scores: [String: Double]
    }

    /// `previous` items keep their slots while their score is within
    /// `hysteresis` of the item that would replace them.
    static func stabilise(current: Snapshot, previous: Snapshot?, hysteresis: Double = 0.03) -> Snapshot {
        guard let previous, !previous.ids.isEmpty else { return current }
        guard current.ids.first != previous.ids.first else {
            // Same head: reorder only where the score gap is real.
            var merged = current.ids
            for (previousIndex, id) in previous.ids.enumerated() where merged.indices.contains(previousIndex) {
                guard let candidate = merged.firstIndex(of: id), candidate > previousIndex else { continue }
                let incumbent = merged[previousIndex]
                let incumbentScore = current.scores[incumbent] ?? 0
                let challengerScore = current.scores[id] ?? 0
                if challengerScore - incumbentScore < hysteresis { continue }
                merged.remove(at: candidate)
                merged.insert(id, at: previousIndex)
            }
            return Snapshot(ids: merged, scores: current.scores)
        }
        // A different top is a real change; accept the new list as is.
        return current
    }

    /// True when the two snapshots are identical in order.
    static func isStable(_ lhs: Snapshot, _ rhs: Snapshot?) -> Bool {
        guard let rhs else { return false }
        return lhs.ids == rhs.ids
    }

    /// Builds a snapshot from a ranked list and a score map.
    static func snapshot(_ ids: [String], scores: [String: Double]) -> Snapshot {
        Snapshot(ids: ids, scores: scores)
    }
}
