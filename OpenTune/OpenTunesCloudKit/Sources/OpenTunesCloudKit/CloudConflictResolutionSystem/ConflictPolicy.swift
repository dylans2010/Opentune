import Foundation

public enum ConflictPolicy: String, Sendable, Codable, CaseIterable {
    case fieldLevelMerge
    case appendOnlyEvents
    case stablePlaylistOrder
    case snapshotRevision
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

public enum ChangeDisposition: String, Sendable, Equatable {
    case apply
    case applyMerge
    case duplicate
    case rejectStale
    case rejectTombstoned
}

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
