import Foundation

/// How far the search index lags behind the library snapshot it last saw.
enum SearchSnapshotStaleness: String, Hashable, Sendable {
    /// Nothing has ever been synchronized — every query needs the snapshot
    /// fallback path.
    case unsynchronized
    /// The index saw this exact revision.
    case current
    /// The index is behind but within the tolerated gap — results may miss
    /// the newest edits yet stay usable.
    case behind
    /// The gap exceeded the tolerated window — searches should re-synchronize
    /// before trusting ranked output.
    case stale
}

struct SearchSnapshotStalenessReport: Sendable {
    var level: SearchSnapshotStaleness
    var indexedRevision: Int?
    var snapshotRevision: Int
    var revisionGap: Int
    var snapshotAge: TimeInterval?
}

/// Classifies the gap between the revision an index synchronized and the
/// revision a fresh snapshot carries.
struct SearchSnapshotStalenessClassifier: Sendable {
    /// Revisions the index may trail before being declared stale.
    var toleratedGap: Int
    /// Snapshots older than this are stale regardless of the revision gap.
    var maximumAge: TimeInterval

    init(toleratedGap: Int = 0, maximumAge: TimeInterval = 24 * 3600) {
        self.toleratedGap = max(0, toleratedGap)
        self.maximumAge = max(0, maximumAge)
    }

    func classify(
        indexedRevision: Int?,
        snapshotRevision: Int,
        hasSynchronizedLibrary: Bool,
        snapshotCapturedAt: Date? = nil,
        now: Date = Date()
    ) -> SearchSnapshotStalenessReport {
        let gap = indexedRevision.map { snapshotRevision - $0 } ?? Int.max
        var level: SearchSnapshotStaleness
        if !hasSynchronizedLibrary || indexedRevision == nil {
            level = .unsynchronized
        } else if gap <= 0 {
            level = .current
        } else if gap <= toleratedGap {
            level = .behind
        } else {
            level = .stale
        }
        var age: TimeInterval?
        if let snapshotCapturedAt {
            age = max(0, now.timeIntervalSince(snapshotCapturedAt))
            if level == .current || level == .behind, let age, age > maximumAge {
                level = .stale
            }
        }
        return SearchSnapshotStalenessReport(
            level: level,
            indexedRevision: indexedRevision,
            snapshotRevision: snapshotRevision,
            revisionGap: gap == Int.max ? -1 : gap,
            snapshotAge: age
        )
    }

    /// True when the caller should kick off a synchronization pass rather than
    /// serve results from what is currently indexed.
    func needsSynchronization(_ report: SearchSnapshotStalenessReport) -> Bool {
        report.level == .unsynchronized || report.level == .stale
    }
}
