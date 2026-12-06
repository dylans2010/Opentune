import Foundation

/// Transport used by `CloudSyncEngine`. Implemented by the trusted backend
/// client; replaced with an in-memory double in tests.
public protocol CloudSyncTransport: Sendable {
    func pullChanges(cursor: String?, limit: Int) async throws -> SyncChangePage
    func pushOperations(_ operations: [SyncPushOperation]) async throws -> SyncPushReceipt
    func status() async throws -> SyncStatusResponse
}

/// Applies an accepted remote change to the relevant local subsystem.
/// Settings, playlists, library and intelligence each provide an applier.
public protocol CloudChangeApplying: Sendable {
    func applyRemoteChange(_ change: SyncChange) async throws
}

public struct SyncReport: Sendable, Equatable {
    public var pushed: Int
    public var rejected: Int
    public var pulled: Int
    public var applied: Int
    public var suppressed: Int
    public var serverRevision: CloudRevision
    public var startedAt: Date
    public var finishedAt: Date

    public init(
        pushed: Int = 0,
        rejected: Int = 0,
        pulled: Int = 0,
        applied: Int = 0,
        suppressed: Int = 0,
        serverRevision: CloudRevision = .zero,
        startedAt: Date = Date(),
        finishedAt: Date = Date()
    ) {
        self.pushed = pushed
        self.rejected = rejected
        self.pulled = pulled
        self.applied = applied
        self.suppressed = suppressed
        self.serverRevision = serverRevision
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    public var duration: TimeInterval { finishedAt.timeIntervalSince(startedAt) }
}

/// Central, per-account synchronization engine.
///
/// Push before pull: local changes reach the cloud first, then the merged
/// result is reproduced locally. Every page is checkpointed, so an interrupted
/// sync resumes instead of restarting. Concurrent `syncNow()` calls share one
/// task, so a foreground event and a timer cannot run two syncs at once.
public actor CloudSyncEngine {
    public enum Status: Sendable, Equatable {
        case idle
        case syncing
        case offline
        case failed(String)
    }

    public private(set) var status: Status = .idle
    public private(set) var lastReport: SyncReport?

    private let accountID: OpenTunesUserID
    private let transport: any CloudSyncTransport
    private let applier: any CloudChangeApplying
    private let outbox: SyncOutbox
    private let checkpoints: SyncCheckpointStore
    private let tombstones: TombstoneStore
    private let pageSize: Int
    private var runningTask: Task<SyncReport, Error>?

    public init(
        accountID: OpenTunesUserID,
        transport: any CloudSyncTransport,
        applier: any CloudChangeApplying,
        outbox: SyncOutbox,
        checkpoints: SyncCheckpointStore,
        tombstones: TombstoneStore,
        pageSize: Int = 200
    ) {
        self.accountID = accountID
        self.transport = transport
        self.applier = applier
        self.outbox = outbox
        self.checkpoints = checkpoints
        self.tombstones = tombstones
        self.pageSize = max(1, pageSize)
    }

    /// Queues a local change for the next sync. Returns immediately; the
    /// change is durable.
    public func enqueue(
        category: SyncCategory,
        recordID: String,
        action: SyncPushOperation.Action,
        payload: Data? = nil
    ) async throws {
        try await outbox.enqueue(category: category, recordID: recordID, action: action, payload: payload)
        if action == .delete {
            try await tombstones.record(CloudTombstone(
                category: category.rawValue,
                recordID: recordID,
                deletedAt: Date(),
                revision: CloudRevision((await checkpoints.current()).serverRevision.value + 1)
            ))
        }
    }

    public func pendingOperationCount() async -> Int {
        await outbox.pendingCount
    }

    /// Runs one complete push+pull cycle. Concurrent callers await the same run.
    @discardableResult
    public func syncNow() async throws -> SyncReport {
        if let runningTask {
            return try await runningTask.value
        }
        let task = Task<SyncReport, Error> { [self] in
            try await performSync()
        }
        runningTask = task
        defer { runningTask = nil }
        return try await task.value
    }

    /// Retries transient failures with exponential backoff. Permanent errors
    /// (authentication, validation) are surfaced immediately.
    @discardableResult
    public func syncWithRetry(maxAttempts: Int = 4) async throws -> SyncReport {
        var attempt = 1
        var delay: TimeInterval = 1
        while true {
            do {
                return try await syncNow()
            } catch let error as CloudError where error.isRetryable && attempt < maxAttempts {
                status = .offline
                try? await Task.sleep(for: .seconds(delay))
                attempt += 1
                delay = min(delay * 2, 30)
            }
        }
    }

    // MARK: - Cycle

    private func performSync() async throws -> SyncReport {
        status = .syncing
        var report = SyncReport(startedAt: Date())
        do {
            try await push(report: &report)
            try await pull(report: &report)
            report.finishedAt = Date()
            report.serverRevision = await checkpoints.current().serverRevision
            lastReport = report
            status = .idle
            try await checkpoints.update { $0.lastFullSyncAt = report.finishedAt }
            return report
        } catch let error as CloudError {
            status = error == .network ? .offline : .failed(error.localizedDescription)
            throw error
        }
    }

    private func push(report: inout SyncReport) async throws {
        // The backend accepts at most 50 atomic operations per batch.
        let operations = await outbox.pending(limit: min(pageSize, 50))
        guard !operations.isEmpty else { return }

        let receipt: SyncPushReceipt
        do {
            receipt = try await transport.pushOperations(operations)
        } catch let error as CloudError {
            if error.isRetryable {
                try await outbox.noteAttempts(operations.map(\.id))
            }
            throw error
        }

        let acceptedIDs = receipt.accepted.map(\.id)
        let rejectedIDs = receipt.rejected.map(\.id)
        try await outbox.acknowledge(acceptedIDs)
        try await outbox.discard(rejectedIDs)

        // A rejected mutation is a permanent outcome (validation or
        // authorization), reported rather than retried forever.
        report.pushed += acceptedIDs.count
        report.rejected += rejectedIDs.count
        if acceptedIDs.isEmpty && rejectedIDs.isEmpty {
            try await outbox.noteAttempts(operations.map(\.id))
        }
        try await checkpoints.update {
            $0.lastPushAt = Date()
            if receipt.serverRevision > $0.serverRevision {
                $0.serverRevision = receipt.serverRevision
            }
        }
    }

    private func pull(report: inout SyncReport) async throws {
        var checkpoint = await checkpoints.current()
        var tombstoneList = await tombstones.all()
        var localRevisions = await localRevisionTable()
        var resolver = SyncConflictResolver(tombstones: tombstoneList, localRevisions: localRevisions)
        var cursor = checkpoint.cursor

        var hasMore = true
        while hasMore {
            let page: SyncChangePage
            do {
                page = try await transport.pullChanges(cursor: cursor, limit: pageSize)
            } catch let error as CloudError {
                // Keep the cursor of the last fully applied page.
                try await checkpoints.update {
                    $0.cursor = cursor
                    $0.lastPullAt = Date()
                }
                throw error
            }

            for change in page.changes.sorted(by: { $0.sequence < $1.sequence }) {
                report.pulled += 1
                let disposition = resolver.disposition(for: change, lastAppliedSequence: checkpoint.lastAppliedSequence)
                switch disposition {
                case .duplicate:
                    continue
                case .rejectStale:
                    continue
                case .rejectTombstoned:
                    report.suppressed += 1
                    try await persistSequence(change.sequence, into: &checkpoint)
                    continue
                case .apply, .applyMerge:
                    try await applier.applyRemoteChange(change)
                    report.applied += 1
                    if change.action == .delete {
                        let tombstone = CloudTombstone(
                            category: change.category,
                            recordID: change.recordID,
                            deletedAt: change.updatedAt,
                            revision: change.revision
                        )
                        try await tombstones.record(tombstone)
                        tombstoneList.append(tombstone)
                        resolver = SyncConflictResolver(tombstones: tombstoneList, localRevisions: localRevisions)
                    }
                    localRevisions["\(change.category)|\(change.recordID)"] = Int64(change.revision.value)
                    resolver = SyncConflictResolver(tombstones: tombstoneList, localRevisions: localRevisions)
                    try await persistSequence(change.sequence, into: &checkpoint)
                }
            }

            if let next = page.nextCursor {
                cursor = next
            } else if !page.changes.isEmpty {
                cursor = String(page.changes.map(\.sequence).max() ?? 0)
            } else if !page.hasMore {
                break
            }

            if page.serverRevision > checkpoint.serverRevision {
                checkpoint.serverRevision = page.serverRevision
            }
            // Checkpoint after every page: an interruption resumes from here.
            let appliedCursor = cursor
            let appliedSequence = checkpoint.lastAppliedSequence
            let serverRevision = checkpoint.serverRevision
            try await checkpoints.update {
                $0.cursor = appliedCursor
                $0.lastAppliedSequence = appliedSequence
                $0.serverRevision = serverRevision
                $0.lastPullAt = Date()
            }

            hasMore = page.hasMore
            if page.changes.isEmpty && page.hasMore { break }
        }
    }

    private func persistSequence(_ sequence: Int64, into checkpoint: inout SyncCheckpoint) async throws {
        guard sequence > checkpoint.lastAppliedSequence else { return }
        checkpoint.lastAppliedSequence = sequence
    }

    private func localRevisionTable() async -> [String: Int64] {
        [:]
    }
}

/// Adapts the HTTP sync routes to `CloudSyncTransport`.
public struct HTTPCloudSyncTransport: CloudSyncTransport {
    private let client: CloudAPIClient

    public init(client: CloudAPIClient) {
        self.client = client
    }

    public func pullChanges(cursor: String?, limit: Int) async throws -> SyncChangePage {
        var query = ["limit": String(limit)]
        if let cursor { query["cursor"] = cursor }
        let request = CloudAPIRequest(method: .get, path: CloudAPIRoutes.syncChanges, query: query)
        return try await client.send(request, as: SyncChangePage.self)
    }

    public func pushOperations(_ operations: [SyncPushOperation]) async throws -> SyncPushReceipt {
        let body = try CloudCoding.encode(SyncBatchRequest(operations: operations))
        let request = CloudAPIRequest(
            method: .post,
            path: CloudAPIRoutes.syncBatch,
            body: body,
            idempotencyKey: operations.map(\.id).sorted().joined(separator: ",")
        )
        return try await client.send(request, as: SyncPushReceipt.self)
    }

    public func status() async throws -> SyncStatusResponse {
        let request = CloudAPIRequest(method: .get, path: CloudAPIRoutes.syncStatus)
        return try await client.send(request, as: SyncStatusResponse.self)
    }
}
