import Foundation

/// One ordered slice of an incremental index update. Removals always precede
/// upserts inside a batch so primary keys are free before inserts land.
struct SearchIndexWriteBatch: Sendable {
    var sequence: Int
    var removals: [String] = []
    var upserts: [SearchIndexDraft] = []

    var isEmpty: Bool { removals.isEmpty && upserts.isEmpty }
    var operationCount: Int { removals.count + upserts.count }
}

/// A chunking of a `SearchIndexPatch` into bounded batches that preserve a
/// safe write order and let callers yield between commits.
struct SearchIndexWritePlan: Sendable {
    var batches: [SearchIndexWriteBatch]
    var totalRemovals: Int
    var totalUpserts: Int

    var isEmpty: Bool { batches.isEmpty }
    var batchCount: Int { batches.count }
}

enum SearchIndexUpdatePlanner {
    /// Splits a patch into batches of at most `batchSize` operations.
    /// All removals are scheduled before upserts; when removals dominate the
    /// first batches this keeps the write working set small.
    static func plan(_ patch: SearchIndexPatch, batchSize: Int = SearchIndex.libraryBatchSize) -> SearchIndexWritePlan {
        let size = max(1, batchSize)
        var batches: [SearchIndexWriteBatch] = []
        var removalCursor = patch.removals.makeIterator()
        var upsertOffset = 0
        var sequence = 0
        while true {
            var batch = SearchIndexWriteBatch(sequence: sequence)
            while batch.operationCount < size, let removal = removalCursor.next() {
                batch.removals.append(removal)
            }
            while batch.operationCount < size, upsertOffset < patch.upserts.count {
                batch.upserts.append(patch.upserts[upsertOffset])
                upsertOffset += 1
            }
            guard !batch.isEmpty else { break }
            batches.append(batch)
            sequence += 1
        }
        return SearchIndexWritePlan(batches: batches, totalRemovals: patch.removals.count, totalUpserts: patch.upserts.count)
    }

    /// An incremental plan is cheaper than a rebuild when the changed share of
    /// the desired set stays below `rebuildFraction` of the whole index.
    static func prefersIncremental(patch: SearchIndexPatch, storedCount: Int, rebuildFraction: Double = 0.6) -> Bool {
        let denominator = max(storedCount, patch.upserts.count + patch.unchangedCount, 1)
        return Double(patch.changeCount) / Double(denominator) <= rebuildFraction
    }
}
