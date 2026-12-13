import Foundation

/// Combined TTL + size-cap eviction for search history: entries older than
/// `maxAge` are dropped, then each content class (queries / selections) is
/// capped, evicting the least-recently-used entries first. Pinned ids always
/// survive both passes.
struct SearchHistoryEvictionPolicy: Sendable, Hashable {
    var maxAge: TimeInterval
    var maxQueries: Int
    var maxSelections: Int

    init(
        maxAge: TimeInterval = 90 * 24 * 3600,
        maxQueries: Int = 30,
        maxSelections: Int = 30
    ) {
        self.maxAge = max(maxAge, 3600)
        self.maxQueries = max(maxQueries, 1)
        self.maxSelections = max(maxSelections, 1)
    }

    init(configuration: SearchConfiguration) {
        self.init(
            maxAge: configuration.historyRetention,
            maxQueries: configuration.historyQueryLimit,
            maxSelections: configuration.historyResultLimit
        )
    }

    /// Returns the entries that should be kept, preserving incoming order.
    /// `pinned` ids are exempt from both the age cutoff and the size caps.
    func evict(_ entries: [SearchHistoryEntry], now: Date = Date(), pinned: Set<String> = []) -> [SearchHistoryEntry] {
        let cutoff = now.addingTimeInterval(-maxAge)
        var kept: [SearchHistoryEntry] = []
        kept.reserveCapacity(entries.count)
        var queries = 0
        var selections = 0
        for entry in entries {
            if pinned.contains(entry.id) {
                kept.append(entry)
                continue
            }
            guard entry.date >= cutoff else { continue }
            if entry.isQuery {
                guard queries < maxQueries else { continue }
                queries += 1
            } else {
                guard selections < maxSelections else { continue }
                selections += 1
            }
            kept.append(entry)
        }
        return kept
    }

    /// The ids that would be dropped — handy when a caller must mirror the
    /// eviction into a side index or usage tracker.
    func evictedIDs(_ entries: [SearchHistoryEntry], now: Date = Date(), pinned: Set<String> = []) -> Set<String> {
        let kept = Set(evict(entries, now: now, pinned: pinned).map(\.id))
        return Set(entries.filter { !kept.contains($0.id) }.map(\.id))
    }
}
