import Foundation

/// Per-category conflict policy. There is deliberately no single global rule.
public enum ConflictPolicy: String, Sendable, Codable, CaseIterable {
    /// Independent fields merge by field revision (settings).
    case fieldLevelMerge
    /// Append-only, idempotent events (listening history).
    case appendOnlyEvents
    /// Stable entry ids and deterministic ordering (playlists).
    case stablePlaylistOrder
    /// Newer snapshot revision wins; stale snapshots are rejected.
    case snapshotRevision
    /// Server-assigned revision and timestamp decide; used for library records
    /// and other content with a single authoritative document.
    case serverRevision

    public var description: String {
        switch self {
        case .fieldLevelMerge: return "Field-level merge; unrelated settings both survive."
        case .appendOnlyEvents: return "Append-only events; duplicates are ignored."
        case .stablePlaylistOrder: return "Stable entry ids; concurrent edits keep unrelated tracks."
        case .snapshotRevision: return "Newest snapshot revision wins; stale snapshots rejected."
        case .serverRevision: return "Server revision and timestamp decide."
        }
    }
}

public enum SyncConflictPolicies {
    public static func policy(for category: String) -> ConflictPolicy {
        switch SyncCategory(rawValue: category) {
        case .settings:
            return .fieldLevelMerge
        case .listeningEvents, .intelligenceSnapshot:
            return category == SyncCategory.listeningEvents.rawValue ? .appendOnlyEvents : .snapshotRevision
        case .playlist, .playlistFolder:
            return .stablePlaylistOrder
        case .musicMemory:
            return .snapshotRevision
        case .library, .downloadRegistry, .lyricsPreferences, .openShareActivity, .playbackSession:
            return .serverRevision
        case nil:
            return .serverRevision
        }
    }
}

/// The decision the engine makes for one incoming change.
public enum ChangeDisposition: String, Sendable, Equatable {
    /// Apply the change as-is.
    case apply
    /// Apply, then merge rather than replace (field-level categories).
    case applyMerge
    /// Ignore: already applied (same or older sequence).
    case duplicate
    /// Reject: a newer local revision or a tombstone supersedes it.
    case rejectStale
    /// Ignore: the record was deleted after this change was made.
    case rejectTombstoned
}

/// Resolves incoming changes against local state for each category policy.
public struct SyncConflictResolver: Sendable {
    private let tombstones: [CloudTombstone]
    private let localRevisions: [String: Int64]

    public init(tombstones: [CloudTombstone] = [], localRevisions: [String: Int64] = [:]) {
        self.tombstones = tombstones
        self.localRevisions = localRevisions
    }

    public func disposition(for change: SyncChange, lastAppliedSequence: Int64) -> ChangeDisposition {
        if change.sequence <= lastAppliedSequence {
            return .duplicate
        }

        let recordKey = "\(change.category)|\(change.recordID)"
        if let localRevision = localRevisions[recordKey], Int64(change.revision.value) < localRevision {
            return .rejectStale
        }

        if change.action != .delete {
            if let tombstone = tombstones.first(where: { $0.category == change.category && $0.recordID == change.recordID }),
               tombstone.deletedAt >= change.updatedAt {
                return .rejectTombstoned
            }
        }

        switch SyncConflictPolicies.policy(for: change.category) {
        case .fieldLevelMerge:
            return .applyMerge
        case .snapshotRevision:
            return localRevisions[recordKey].map { Int64(change.revision.value) <= $0 ? .rejectStale : .apply } ?? .apply
        default:
            return .apply
        }
    }
}
