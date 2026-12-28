import Foundation

/// Bounded exponential back-off with jitter. There is no infinite retry loop.
public struct WSERetryPolicy: Codable, Sendable, Equatable {
    public var baseDelay: TimeInterval
    public var multiplier: Double
    public var maximumDelay: TimeInterval
    public var maximumAttempts: Int
    public var jitterFraction: Double

    public init(
        baseDelay: TimeInterval = 5,
        multiplier: Double = 2,
        maximumDelay: TimeInterval = 300,
        maximumAttempts: Int = 6,
        jitterFraction: Double = 0.25
    ) {
        self.baseDelay = baseDelay
        self.multiplier = multiplier
        self.maximumDelay = maximumDelay
        self.maximumAttempts = maximumAttempts
        self.jitterFraction = jitterFraction
    }

    public func shouldRetry(afterAttempts attempts: Int) -> Bool {
        attempts < maximumAttempts
    }

    /// Delay before the next attempt. `randomUnit` is in 0...1; tests pass a
    /// fixed value, production passes a system random value.
    public func delay(forAttempt attempts: Int, randomUnit: Double = 1.0) -> TimeInterval {
        let exponent = max(0, Double(max(1, attempts) - 1))
        let raw = min(maximumDelay, baseDelay * pow(multiplier, exponent))
        let jitter = raw * max(0, min(1, randomUnit)) * jitterFraction
        return min(maximumDelay, raw + jitter)
    }
}

public enum WSERetryManager {
    public static func nextAttemptDate(attempts: Int, now: Date = Date(), policy: WSERetryPolicy = WSERetryPolicy(), randomUnit: Double = Double.random(in: 0...1)) -> Date? {
        guard policy.shouldRetry(afterAttempts: attempts) else { return nil }
        return now.addingTimeInterval(policy.delay(forAttempt: attempts, randomUnit: randomUnit))
    }
}

public struct WSETransferProgress: Sendable, Equatable {
    public var total: Int
    public var completed: Int
    public var awaitingAck: Int
    public var failed: Int
    public var bytesTransferred: Int64
    public var bytesExpected: Int64

    public var fraction: Double? {
        guard bytesExpected > 0 else { return nil }
        return min(1, max(0, Double(bytesTransferred) / Double(bytesExpected)))
    }
}

/// Persisted queue of every synchronization operation. Survives process
/// termination; the platform layer writes it with an atomic file write.
public struct WSETransferQueue: Codable, Sendable, Equatable {
    public var tasks: [WSETransferTask]

    public init(tasks: [WSETransferTask] = []) {
        self.tasks = tasks
    }

    private static func deduplicationKey(for task: WSETransferTask) -> String {
        switch task.kind {
        case .snapshot:
            return "snapshot|\(task.snapshotID ?? "")|\(task.targetRevision)"
        case .snapshotSegment:
            return "snapshotSegment|\(task.snapshotID ?? "")|\(task.itemID ?? "")|\(task.targetRevision)"
        case .audio, .artwork, .lyrics:
            return "\(task.kind.rawValue)|\(task.itemID ?? task.transferID)|\(task.targetRevision)"
        }
    }

    /// Adds a task unless the same work is already queued or active.
    @discardableResult
    public mutating func enqueue(_ task: WSETransferTask, at date: Date = Date()) -> Bool {
        let key = Self.deduplicationKey(for: task)
        if tasks.contains(where: { $0.transferID == task.transferID }) { return false }
        if tasks.contains(where: { Self.deduplicationKey(for: $0) == key && $0.state != .complete && $0.state != .cancelled && $0.state != .failed }) {
            return false
        }
        var copy = task
        copy.createdAt = date
        copy.updatedAt = date
        if copy.nextAttemptAt == nil, copy.state == .failed || copy.state == .pending {
            copy.nextAttemptAt = nil
        }
        tasks.append(copy)
        return true
    }

    public func task(transferID: String) -> WSETransferTask? {
        tasks.first { $0.transferID == transferID }
    }

    public mutating func update(transferID: String, at date: Date = Date(), _ change: (inout WSETransferTask) -> Void) {
        guard let index = tasks.firstIndex(where: { $0.transferID == transferID }) else { return }
        change(&tasks[index])
        tasks[index].updatedAt = date
    }

    public mutating func markQueued(transferID: String, at date: Date = Date()) {
        update(transferID: transferID, at: date) {
            $0.state = .queued
            $0.failure = nil
        }
    }

    public mutating func markTransferring(transferID: String, at date: Date = Date()) {
        update(transferID: transferID, at: date) {
            $0.state = .transferring
            $0.lastKnownProgress = 0
        }
    }

    public mutating func updateProgress(transferID: String, progress: Double, at date: Date = Date()) {
        update(transferID: transferID, at: date) {
            $0.lastKnownProgress = min(1, max(0, progress))
        }
    }

    /// Marks a transfer complete. A receipt is required; without it the task
    /// waits in `awaitingAck` instead of being treated as done.
    public mutating func markAwaitingAcknowledgment(transferID: String, at date: Date = Date()) {
        update(transferID: transferID, at: date) {
            $0.state = .awaitingAck
            $0.ackState = .pending
            $0.lastKnownProgress = 1
        }
    }

    public mutating func acknowledge(transferID: String, receipt: WSETransferReceipt, at date: Date = Date()) {
        update(transferID: transferID, at: date) {
            $0.state = receipt.state == .failed ? .failed : .complete
            $0.ackState = .acknowledged
            $0.failure = receipt.error
            $0.nextAttemptAt = nil
        }
    }

    /// Records a failure. Returns true when the task is scheduled for a retry.
    @discardableResult
    public mutating func markFailed(
        transferID: String,
        reason: String,
        policy: WSERetryPolicy = WSERetryPolicy(),
        at date: Date = Date(),
        randomUnit: Double = Double.random(in: 0...1)
    ) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.transferID == transferID }) else { return false }
        tasks[index].attempts += 1
        tasks[index].failure = reason
        tasks[index].updatedAt = date
        if let next = WSERetryManager.nextAttemptDate(attempts: tasks[index].attempts, now: date, policy: policy, randomUnit: randomUnit) {
            tasks[index].state = .pending
            tasks[index].nextAttemptAt = next
            return true
        }
        tasks[index].state = .failed
        tasks[index].nextAttemptAt = nil
        return false
    }

    public mutating func cancel(transferID: String, at date: Date = Date()) {
        update(transferID: transferID, at: date) {
            $0.state = .cancelled
            $0.nextAttemptAt = nil
        }
    }

    public mutating func retry(transferID: String, at date: Date = Date()) {
        update(transferID: transferID, at: date) {
            guard $0.state == .failed || $0.state == .cancelled else { return }
            $0.state = .pending
            $0.attempts = 0
            $0.failure = nil
            $0.nextAttemptAt = nil
        }
    }

    /// Tasks ready to run now, highest priority ordering: snapshots first,
    /// then audio, artwork, lyrics; ties by size then creation date.
    public func readyTasks(at date: Date = Date()) -> [WSETransferTask] {
        tasks
            .filter { task in
                guard task.state == .pending || task.state == .queued else { return false }
                if let next = task.nextAttemptAt, next > date { return false }
                return true
            }
            .sorted { lhs, rhs in
                let left = Self.priority(of: lhs.kind)
                let right = Self.priority(of: rhs.kind)
                if left != right { return left < right }
                if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes < rhs.sizeBytes }
                return lhs.createdAt < rhs.createdAt
            }
    }

    public static func priority(of kind: WSETransferKind) -> Int {
        switch kind {
        case .snapshot, .snapshotSegment: return 1
        case .audio: return 2
        case .artwork: return 3
        case .lyrics: return 4
        }
    }

    public mutating func removeCompleted(olderThan date: Date) {
        tasks.removeAll { task in
            (task.state == .complete || task.state == .cancelled) && task.updatedAt < date
        }
    }

    public var pendingCount: Int {
        tasks.filter { $0.state != .complete && $0.state != .cancelled && $0.state != .failed }.count
    }

    public var awaitingAcknowledgmentCount: Int {
        tasks.filter { $0.state == .awaitingAck || $0.ackState == .pending }.count
    }

    public var failedCount: Int {
        tasks.filter { $0.state == .failed }.count
    }

    public func progress() -> WSETransferProgress {
        var completed = 0
        var awaiting = 0
        var failed = 0
        var bytesTransferred: Int64 = 0
        var bytesExpected: Int64 = 0
        for task in tasks {
            switch task.state {
            case .complete: completed += 1
            case .awaitingAck: awaiting += 1
            case .failed: failed += 1
            default: break
            }
            if task.state != .cancelled {
                bytesExpected += max(0, task.sizeBytes)
                bytesTransferred += Int64(Double(max(0, task.sizeBytes)) * min(1, max(0, task.lastKnownProgress)))
            }
        }
        return WSETransferProgress(
            total: tasks.count,
            completed: completed,
            awaitingAck: awaiting,
            failed: failed,
            bytesTransferred: bytesTransferred,
            bytesExpected: bytesExpected
        )
    }
}

/// Temporary per-run existence check for files referenced by queued tasks.
public enum WSETransferQueueValidation {
    public static func validateSources(queue: WSETransferQueue) -> [String] {
        var missing: [String] = []
        for task in queue.tasks where task.state == .pending || task.state == .queued || task.state == .transferring {
            if let path = task.sourceFilePath, !FileManager.default.fileExists(atPath: path) {
                missing.append(task.transferID)
            }
        }
        return missing
    }
}
