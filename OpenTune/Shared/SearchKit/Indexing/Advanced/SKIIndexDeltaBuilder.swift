import Foundation

/// Compares two fingerprint snapshots and produces the minimal upsert/delete
/// plan an incremental index sync needs.
struct SKIIndexDeltaBuilder: Sendable {
    struct Plan: Sendable, Equatable {
        var inserted: [String]
        var updated: [String]
        var removed: [String]
        var unchanged: Int

        var isEmpty: Bool { inserted.isEmpty && updated.isEmpty && removed.isEmpty }
    }

    let previous: [String: String]
    let current: [String: String]

    init(previous: [String: String], current: [String: String]) {
        self.previous = previous
        self.current = current
    }

    func plan() -> Plan {
        var inserted: [String] = []
        var updated: [String] = []
        var removed: [String] = []
        var unchanged = 0

        for (id, fingerprint) in current {
            guard let old = previous[id] else {
                inserted.append(id)
                continue
            }
            if old == fingerprint {
                unchanged += 1
            } else {
                updated.append(id)
            }
        }
        for id in previous.keys where current[id] == nil {
            removed.append(id)
        }
        return Plan(
            inserted: inserted.sorted(),
            updated: updated.sorted(),
            removed: removed.sorted(),
            unchanged: unchanged
        )
    }

    /// Fraction of documents that did not change — the figure to log for a
    /// sync that did no real work.
    func unchangedRatio() -> Double {
        let total = max(previous.count, current.count)
        guard total > 0 else { return 1 }
        return Double(current.filter { previous[$0.key] == $0.value }.count) / Double(total)
    }
}
