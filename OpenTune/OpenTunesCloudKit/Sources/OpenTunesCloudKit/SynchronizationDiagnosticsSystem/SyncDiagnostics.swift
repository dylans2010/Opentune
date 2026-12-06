import Foundation

/// Real, non-fabricated synchronization state for the Cloud Sync screen.
public struct CloudDiagnosticsSnapshot: Codable, Sendable, Equatable {
    public var accountID: OpenTunesUserID
    public var deviceID: DeviceID
    public var syncStatus: String
    public var pendingOperations: Int
    public var lastSyncAt: Date?
    public var lastSyncDuration: TimeInterval?
    public var lastSyncPushed: Int
    public var lastSyncPulled: Int
    public var lastSyncSuppressed: Int
    public var serverRevision: CloudRevision
    public var cursor: String?
    public var tombstoneCount: Int
    public var acceptedSnapshotRevisions: [String: Int64]
    public var lastError: String?

    public init(
        accountID: OpenTunesUserID,
        deviceID: DeviceID,
        syncStatus: String = "idle",
        pendingOperations: Int = 0,
        lastSyncAt: Date? = nil,
        lastSyncDuration: TimeInterval? = nil,
        lastSyncPushed: Int = 0,
        lastSyncPulled: Int = 0,
        lastSyncSuppressed: Int = 0,
        serverRevision: CloudRevision = .zero,
        cursor: String? = nil,
        tombstoneCount: Int = 0,
        acceptedSnapshotRevisions: [String: Int64] = [:],
        lastError: String? = nil
    ) {
        self.accountID = accountID
        self.deviceID = deviceID
        self.syncStatus = syncStatus
        self.pendingOperations = pendingOperations
        self.lastSyncAt = lastSyncAt
        self.lastSyncDuration = lastSyncDuration
        self.lastSyncPushed = lastSyncPushed
        self.lastSyncPulled = lastSyncPulled
        self.lastSyncSuppressed = lastSyncSuppressed
        self.serverRevision = serverRevision
        self.cursor = cursor
        self.tombstoneCount = tombstoneCount
        self.acceptedSnapshotRevisions = acceptedSnapshotRevisions
        self.lastError = lastError
    }
}

/// Collects diagnostics from the live systems on demand.
public actor SynchronizationDiagnostics {
    private let accountID: OpenTunesUserID
    private let deviceID: DeviceID
    private let outbox: SyncOutbox
    private let checkpoints: SyncCheckpointStore
    private let tombstones: TombstoneStore
    private let snapshotStore: IntelligenceSnapshotStore
    private weak var engine: CloudSyncEngine?

    public init(
        accountID: OpenTunesUserID,
        deviceID: DeviceID,
        outbox: SyncOutbox,
        checkpoints: SyncCheckpointStore,
        tombstones: TombstoneStore,
        snapshotStore: IntelligenceSnapshotStore,
        engine: CloudSyncEngine
    ) {
        self.accountID = accountID
        self.deviceID = deviceID
        self.outbox = outbox
        self.checkpoints = checkpoints
        self.tombstones = tombstones
        self.snapshotStore = snapshotStore
        self.engine = engine
    }

    public func snapshot() async -> CloudDiagnosticsSnapshot {
        let checkpoint = await checkpoints.current()
        let report = await engine?.lastReport
        let status = await engine?.status ?? .idle
        let pending = await outbox.pendingCount
        let tombstoneCount = await tombstones.all().count
        let revisions = await snapshotStore.acceptedRevisionSnapshot()

        return CloudDiagnosticsSnapshot(
            accountID: accountID,
            deviceID: deviceID,
            syncStatus: Self.label(for: status),
            pendingOperations: pending,
            lastSyncAt: report?.finishedAt ?? checkpoint.lastFullSyncAt,
            lastSyncDuration: report?.duration,
            lastSyncPushed: report?.pushed ?? 0,
            lastSyncPulled: report?.pulled ?? 0,
            lastSyncSuppressed: report?.suppressed ?? 0,
            serverRevision: checkpoint.serverRevision,
            cursor: checkpoint.cursor,
            tombstoneCount: tombstoneCount,
            acceptedSnapshotRevisions: revisions,
            lastError: Self.errorLabel(for: status)
        )
    }

    private static func label(for status: CloudSyncEngine.Status) -> String {
        switch status {
        case .idle: return "idle"
        case .syncing: return "syncing"
        case .offline: return "offline"
        case .failed: return "failed"
        }
    }

    private static func errorLabel(for status: CloudSyncEngine.Status) -> String? {
        if case .failed(let message) = status { return message }
        return nil
    }
}
