import Foundation

/// Per-entry last-used bookkeeping, layered on top of `SearchHistoryEntry`'s
/// own `date` (which records first sighting). An entry that keeps being tapped
/// stays warm; one that is never re-used goes stale and becomes a prune
/// candidate even while it is still inside the retention window.
struct SearchHistoryUsageTracker: Codable, Sendable {
    static let defaultStaleAfter: TimeInterval = 45 * 24 * 3600

    private(set) var lastUsed: [String: Date] // history entry id -> last tap

    init(lastUsed: [String: Date] = [:]) {
        self.lastUsed = lastUsed
    }

    private enum CodingKeys: String, CodingKey {
        case lastUsed
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastUsed = try container.decodeIfPresent([String: Date].self, forKey: .lastUsed) ?? [:]
    }

    mutating func noteUsed(_ entryID: String, at now: Date = Date()) {
        guard !entryID.isEmpty else { return }
        lastUsed[entryID] = now
    }

    /// Effective recency for an entry: last explicit use, else its own date.
    func lastUsedDate(for entry: SearchHistoryEntry) -> Date {
        max(lastUsed[entry.id] ?? .distantPast, entry.date)
    }

    /// Entries ordered by effective recency, most recently used first.
    func sortedByRecency(_ entries: [SearchHistoryEntry]) -> [SearchHistoryEntry] {
        entries.sorted { lastUsedDate(for: $0) > lastUsedDate(for: $1) }
    }

    /// Ids whose effective recency is older than `staleAfter` — the entries a
    /// pruning pass may drop even though their creation date is still fresh
    /// enough for the store's retention window.
    func staleIDs(in entries: [SearchHistoryEntry], staleAfter: TimeInterval = SearchHistoryUsageTracker.defaultStaleAfter, now: Date = Date()) -> Set<String> {
        let cutoff = now.addingTimeInterval(-staleAfter)
        return Set(entries.filter { lastUsedDate(for: $0) < cutoff }.map(\.id))
    }

    /// Drops bookkeeping for entries that no longer exist.
    mutating func reconcile(keeping entryIDs: Set<String>) {
        lastUsed = lastUsed.filter { entryIDs.contains($0.key) }
    }
}
