import Foundation

/// Durable pull/push progress for one account.
public struct SyncCheckpoint: Codable, Sendable, Equatable {
    /// Opaque server cursor for incremental change feeds.
    public var cursor: String?
    /// Highest change sequence applied locally.
    public var lastAppliedSequence: Int64
    /// Highest server revision this device has adopted.
    public var serverRevision: CloudRevision
    public var lastPullAt: Date?
    public var lastPushAt: Date?
    public var lastFullSyncAt: Date?

    public init(
        cursor: String? = nil,
        lastAppliedSequence: Int64 = 0,
        serverRevision: CloudRevision = .zero,
        lastPullAt: Date? = nil,
        lastPushAt: Date? = nil,
        lastFullSyncAt: Date? = nil
    ) {
        self.cursor = cursor
        self.lastAppliedSequence = lastAppliedSequence
        self.serverRevision = serverRevision
        self.lastPullAt = lastPullAt
        self.lastPushAt = lastPushAt
        self.lastFullSyncAt = lastFullSyncAt
    }
}

public actor SyncCheckpointStore {
    private let fileURL: URL
    private var checkpoint: SyncCheckpoint

    public init(accountID: OpenTunesUserID, paths: CloudPaths = CloudPaths()) {
        let directory = paths.accountDirectory(accountID)
        self.fileURL = paths.file("sync-checkpoint.json", in: directory)
        self.checkpoint = (try? CloudFileStore.load(SyncCheckpoint.self, from: fileURL)) ?? SyncCheckpoint()
    }

    public func current() -> SyncCheckpoint { checkpoint }

    public func update(_ mutate: (inout SyncCheckpoint) -> Void) throws {
        var copy = checkpoint
        mutate(&copy)
        try CloudFileStore.save(copy, to: fileURL)
        checkpoint = copy
    }

    public func resetCursor() throws {
        var copy = checkpoint
        copy.cursor = nil
        copy.lastAppliedSequence = 0
        try CloudFileStore.save(copy, to: fileURL)
        checkpoint = copy
    }
}

/// A deletion marker that stops a stale device from resurrecting content.
public struct CloudTombstone: Codable, Hashable, Sendable {
    public var category: String
    public var recordID: String
    public var deletedAt: Date
    public var revision: CloudRevision

    public init(category: String, recordID: String, deletedAt: Date, revision: CloudRevision) {
        self.category = category
        self.recordID = recordID
        self.deletedAt = deletedAt
        self.revision = revision
    }

    public var key: String { "\(category)|\(recordID)" }
}

public actor TombstoneStore {
    private struct State: Codable, Sendable {
        var tombstones: [CloudTombstone]
    }

    private let fileURL: URL
    private var state: State

    public init(accountID: OpenTunesUserID, paths: CloudPaths = CloudPaths()) {
        let directory = paths.accountDirectory(accountID)
        self.fileURL = paths.file("tombstones.json", in: directory)
        let loaded = (try? CloudFileStore.load(State.self, from: fileURL)) ?? nil
        self.state = loaded ?? State(tombstones: [])
    }

    public func record(_ tombstone: CloudTombstone) throws {
        state.tombstones.removeAll { $0.key == tombstone.key }
        state.tombstones.append(tombstone)
        try persist()
    }

    public func tombstone(category: String, recordID: String) -> CloudTombstone? {
        state.tombstones.first { $0.category == category && $0.recordID == recordID }
    }

    /// `true` when the record was deleted after the incoming change was made.
    public func suppresses(category: String, recordID: String, changeUpdatedAt: Date) -> Bool {
        guard let tombstone = tombstone(category: category, recordID: recordID) else {
            return false
        }
        return tombstone.deletedAt >= changeUpdatedAt
    }

    public func all() -> [CloudTombstone] { state.tombstones }

    public func prune(deletedBefore cutoff: Date) throws {
        state.tombstones.removeAll { $0.deletedAt < cutoff }
        try persist()
    }

    private func persist() throws {
        try CloudFileStore.save(state, to: fileURL)
    }
}
