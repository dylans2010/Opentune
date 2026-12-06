import Foundation

/// Durable pending-operation queue for one account.
///
/// Operations survive termination and restart. A newer operation for the same
/// record replaces a still-pending older one, so a small edit followed by a
/// delete produces a single delete rather than a replay of both.
public actor SyncOutbox {
    private struct State: Codable, Sendable {
        var operations: [SyncPushOperation]
    }

    private let fileURL: URL
    private var state: State

    public init(accountID: OpenTunesUserID, paths: CloudPaths = CloudPaths()) {
        let directory = paths.accountDirectory(accountID)
        self.fileURL = paths.file("outbox.json", in: directory)
        self.state = (try? CloudFileStore.load(State.self, from: fileURL)) ?? State(operations: [])
    }

    public var pendingCount: Int { state.operations.count }

    /// Queues a local change, coalescing with any pending operation for the
    /// same record. Returns the operation that will be pushed.
    @discardableResult
    public func enqueue(
        category: SyncCategory,
        recordID: String,
        action: SyncPushOperation.Action,
        payload: Data? = nil,
        at date: Date = Date()
    ) throws -> SyncPushOperation {
        state.operations.removeAll { $0.category == category.rawValue && $0.recordID == recordID }
        let operation = SyncPushOperation(
            category: category.rawValue,
            recordID: recordID,
            action: action,
            payload: action == .delete ? nil : payload,
            clientTimestamp: date
        )
        state.operations.append(operation)
        try persist()
        return operation
    }

    public func pending(limit: Int = 200) -> [SyncPushOperation] {
        Array(state.operations.prefix(max(0, limit)))
    }

    public func allPending() -> [SyncPushOperation] {
        state.operations
    }

    /// Removes confirmed operations.
    public func acknowledge(_ identifiers: [String]) throws {
        let ids = Set(identifiers)
        guard !ids.isEmpty else { return }
        state.operations.removeAll { ids.contains($0.id) }
        try persist()
    }

    /// Removes permanently rejected operations (validation or authorization
    /// failures). Transient failures stay queued.
    public func discard(_ identifiers: [String]) throws {
        try acknowledge(identifiers)
    }

    /// Records a transient failure without losing the change.
    public func noteAttempts(_ identifiers: [String]) throws {
        let ids = Set(identifiers)
        guard !ids.isEmpty else { return }
        for index in state.operations.indices where ids.contains(state.operations[index].id) {
            state.operations[index].attempt += 1
        }
        try persist()
    }

    public func clear() {
        state = State(operations: [])
        CloudFileStore.remove(at: fileURL)
    }

    private func persist() throws {
        try CloudFileStore.save(state, to: fileURL)
    }
}
