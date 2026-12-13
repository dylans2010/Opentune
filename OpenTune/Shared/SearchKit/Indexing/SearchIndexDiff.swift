import Foundation

/// The minimal mutation needed to move an index from one record set to
/// another: drafts to (re)write and entity identifiers to drop. Pure value —
/// produced by `SearchIndexDiffer`, consumed by `SearchIndexUpdatePlanner`.
struct SearchIndexPatch: Sendable {
    /// Drafts whose entity is missing from the stored set or whose content
    /// hash changed.
    var upserts: [SearchIndexDraft] = []
    /// Entity identifiers present in the stored set but absent from the
    /// desired set.
    var removals: [String] = []
    /// Desired entities already stored with an identical content hash.
    var unchangedCount = 0

    var isEmpty: Bool { upserts.isEmpty && removals.isEmpty }
    var changeCount: Int { upserts.count + removals.count }
}

enum SearchIndexDiffer {
    /// Diffs desired drafts against the index's stored `entity_id →
    /// content_hash` map — the same shape the synchronizer queries.
    static func patch(desired: [SearchIndexDraft], storedHashes: [String: String]) -> SearchIndexPatch {
        var patch = SearchIndexPatch()
        var seen = Set<String>()
        for draft in desired {
            guard seen.insert(draft.entity.id).inserted else { continue }
            if storedHashes[draft.entity.id] == draft.contentHash {
                patch.unchangedCount += 1
            } else {
                patch.upserts.append(draft)
            }
        }
        patch.removals = storedHashes.keys.filter { !seen.contains($0) }.sorted()
        return patch
    }

    /// Diffs two draft sets directly, e.g. consecutive library snapshots —
    /// useful when no stored state is available.
    static func patch(from previous: [SearchIndexDraft], to current: [SearchIndexDraft]) -> SearchIndexPatch {
        var stored: [String: String] = [:]
        stored.reserveCapacity(previous.count)
        for draft in previous where stored[draft.entity.id] == nil {
            stored[draft.entity.id] = draft.contentHash
        }
        return patch(desired: current, storedHashes: stored)
    }

    /// Restricts a diff's *upserts* to drafts carrying a flag mask — lets the
    /// caller stage library rows and catalog rows as two independent passes.
    /// Removals are left empty: a stored row outside the mask is not garbage
    /// just because this pass does not own it.
    static func patch(desired: [SearchIndexDraft], storedHashes: [String: String], restrictedTo mask: SearchIndexFlags) -> SearchIndexPatch {
        var patch = patch(desired: desired.filter { !$0.flags.isDisjoint(with: mask) }, storedHashes: storedHashes)
        patch.removals = []
        return patch
    }
}
