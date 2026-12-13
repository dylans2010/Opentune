import Foundation

/// Lightweight summary of a stored index row — everything a compaction pass
/// needs without decoding the entity payload.
struct SearchStoredSummary: Sendable {
    var entityID: String
    var flags: SearchIndexFlags
    var contentHash: String
    var updatedAt: Date

    var isCatalogOnly: Bool { flags.isDisjoint(with: .libraryMask) && flags.contains(.catalogCached) }
    var isOrphaned: Bool { flags.isDisjoint(with: .libraryMask) && !flags.contains(.catalogCached) }
}

/// The rows a maintenance pass should delete, detach or investigate.
struct SearchCompactionPlan: Sendable {
    /// Rows carrying no membership information at all — orphaned garbage.
    var orphanedEntityIDs: [String] = []
    /// Catalog-cache rows unused for longer than the retention window.
    var expiredCatalogIDs: [String] = []
    /// Identifiers that appear twice — only the first occurrence is kept.
    var duplicateEntityIDs: [String] = []
    /// Catalog rows whose entity is also in the desired set — candidates to
    /// keep but re-stamp, never delete.
    var retainedCatalogCount = 0

    var deletionCount: Int { orphanedEntityIDs.count + expiredCatalogIDs.count + duplicateEntityIDs.count }
    var isEmpty: Bool { deletionCount == 0 }
}

enum SearchIndexCompactionPlanner {
    static let defaultCatalogRetention: TimeInterval = 14 * 24 * 3600

    /// Scans the stored summaries once and classifies deletable rows.
    /// `desiredIDs` is the set the current snapshot wants; a catalog-cached
    /// row in that set is live data, not garbage.
    static func plan(
        stored: [SearchStoredSummary],
        desiredIDs: Set<String>,
        catalogRetention: TimeInterval = defaultCatalogRetention,
        now: Date = Date()
    ) -> SearchCompactionPlan {
        var plan = SearchCompactionPlan()
        var seen = Set<String>()
        for (offset, summary) in stored.enumerated() {
            if offset % 512 == 0, Task.isCancelled { break }
            guard seen.insert(summary.entityID).inserted else {
                plan.duplicateEntityIDs.append(summary.entityID)
                continue
            }
            if desiredIDs.contains(summary.entityID) {
                if summary.isCatalogOnly { plan.retainedCatalogCount += 1 }
                continue
            }
            if summary.isOrphaned {
                plan.orphanedEntityIDs.append(summary.entityID)
            } else if summary.isCatalogOnly, now.timeIntervalSince(summary.updatedAt) > catalogRetention {
                plan.expiredCatalogIDs.append(summary.entityID)
            }
        }
        return plan
    }

    /// Rows missing from `stored` but present in `desired` — the writes a
    /// compaction pass must never touch while deleting neighbors.
    static func missingFromIndex(stored: [SearchStoredSummary], desiredIDs: Set<String>) -> Set<String> {
        let present = Set(stored.map(\.entityID))
        return desiredIDs.subtracting(present)
    }
}
