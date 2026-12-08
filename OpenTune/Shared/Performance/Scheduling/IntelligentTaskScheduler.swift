import Foundation

enum TaskSchedulerError: Error, Equatable {
    case queueFull(WorkloadPriority)
    case deadlineExceeded
}

struct TaskSchedulerDiagnostics: Equatable, Sendable {
    var running: [WorkloadPriority: Int]
    var queued: [WorkloadPriority: Int]
    var completed: Int
    var rejected: Int
    var expired: Int
    var cancelled: Int
    var coalesced: Int
    var peakQueueDepth: Int
    var totalExecutionSeconds: TimeInterval
    var longestWaitSeconds: TimeInterval

    var totalRunning: Int { running.values.reduce(0, +) }
    var totalQueued: Int { queued.values.reduce(0, +) }
}

actor IntelligentTaskScheduler {
    private struct Waiter {
        let id: UInt64
        let priority: WorkloadPriority
        let enqueuedAt: TimeInterval
        let deadline: TimeInterval?
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let queueLimits: [WorkloadPriority: Int]
    private let agingInterval: TimeInterval
    private let clock: any PerformanceClock
    private let limitsProvider: @Sendable () -> ConcurrencyLimits

    private var waiters: [Waiter] = []
    private var running: [WorkloadPriority: Int] = [:]
    private var keyed: [String: (id: UInt64, priority: WorkloadPriority, task: Task<Void, Never>)] = [:]
    private var nextID: UInt64 = 0
    private var completed = 0
    private var rejected = 0
    private var expired = 0
    private var cancelled = 0
    private var coalesced = 0
    private var peakQueueDepth = 0
    private var totalExecution: TimeInterval = 0
    private var longestWait: TimeInterval = 0

    init(
        configuration: PerformanceConfiguration = .standard,
        clock: any PerformanceClock = SystemPerformanceClock(),
        limits: @escaping @Sendable () -> ConcurrencyLimits
    ) {
        queueLimits = configuration.schedulerQueueLimits
        agingInterval = max(0.001, configuration.schedulerAgingInterval)
        self.clock = clock
        limitsProvider = limits
    }

    func run<T: Sendable>(
        priority: WorkloadPriority,
        deadline: TimeInterval? = nil,
        operation: @Sendable () async throws -> T
    ) async throws -> T {
        try await acquire(priority: priority, deadline: deadline)
        let started = clock.now
        defer {
            totalExecution += clock.now - started
            release(priority)
        }
        try Task.checkCancellation()
        return try await operation()
    }

    @discardableResult
    func submit(
        key: String,
        priority: WorkloadPriority,
        deadline: TimeInterval? = nil,
        replaceExisting: Bool = false,
        operation: @escaping @Sendable () async -> Void
    ) -> Bool {
        if let existing = keyed[key] {
            guard replaceExisting else {
                coalesced += 1
                return false
            }
            existing.task.cancel()
            keyed[key] = nil
        }
        let pending = keyed.values.reduce(0) { $0 + ($1.priority == priority ? 1 : 0) }
        guard priority == .critical || pending < (queueLimits[priority] ?? Int.max) else {
            rejected += 1
            return false
        }
        nextID &+= 1
        let id = nextID
        let task = Task(priority: priority.taskPriority) { [weak self] in
            guard let self else { return }
            _ = try? await self.run(priority: priority, deadline: deadline) { await operation() }
            await self.finishKeyed(key, id: id)
        }
        keyed[key] = (id, priority, task)
        return true
    }

    func cancel(key: String) {
        guard let entry = keyed.removeValue(forKey: key) else { return }
        entry.task.cancel()
    }

    func cancelAll(atOrBelow priority: WorkloadPriority) {
        for (key, entry) in keyed where entry.priority >= priority {
            entry.task.cancel()
            keyed[key] = nil
        }
        let doomed = waiters.filter { $0.priority >= priority }
        waiters.removeAll { $0.priority >= priority }
        for waiter in doomed {
            cancelled += 1
            waiter.continuation.resume(throwing: CancellationError())
        }
    }

    func isScheduled(key: String) -> Bool { keyed[key] != nil }

    func policyDidChange() {
        drain()
    }

    func diagnostics() -> TaskSchedulerDiagnostics {
        var queued: [WorkloadPriority: Int] = [:]
        for waiter in waiters { queued[waiter.priority, default: 0] += 1 }
        return TaskSchedulerDiagnostics(
            running: running,
            queued: queued,
            completed: completed,
            rejected: rejected,
            expired: expired,
            cancelled: cancelled,
            coalesced: coalesced,
            peakQueueDepth: peakQueueDepth,
            totalExecutionSeconds: totalExecution,
            longestWaitSeconds: longestWait
        )
    }

    private func finishKeyed(_ key: String, id: UInt64) {
        if keyed[key]?.id == id { keyed[key] = nil }
    }

    private func queuedCount(_ priority: WorkloadPriority) -> Int {
        waiters.reduce(0) { $0 + ($1.priority == priority ? 1 : 0) }
    }

    private func acquire(priority: WorkloadPriority, deadline: TimeInterval?) async throws {
        try Task.checkCancellation()
        if priority == .critical {
            running[priority, default: 0] += 1
            return
        }
        let limits = limitsProvider()
        if canStart(priority, limits: limits), !hasEligibleWaiter(aheadOf: priority, limits: limits) {
            running[priority, default: 0] += 1
            return
        }
        guard queuedCount(priority) < (queueLimits[priority] ?? Int.max) else {
            rejected += 1
            throw TaskSchedulerError.queueFull(priority)
        }
        nextID &+= 1
        let id = nextID
        let now = clock.now
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append(Waiter(
                    id: id,
                    priority: priority,
                    enqueuedAt: now,
                    deadline: deadline.map { now + $0 },
                    continuation: continuation
                ))
                peakQueueDepth = max(peakQueueDepth, waiters.count)
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: UInt64) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        cancelled += 1
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func release(_ priority: WorkloadPriority) {
        let current = running[priority, default: 0]
        running[priority] = current <= 1 ? nil : current - 1
        completed += 1
        drain()
    }

    private func canStart(_ priority: WorkloadPriority, limits: ConcurrencyLimits) -> Bool {
        if priority == .critical { return true }
        guard running[priority, default: 0] < limits.limit(for: priority) else { return false }
        if priority == .high { return true }
        let nonCritical = running.reduce(0) { $0 + ($1.key == .critical ? 0 : $1.value) }
        return nonCritical < limits.total
    }

    private func hasEligibleWaiter(aheadOf priority: WorkloadPriority, limits: ConcurrencyLimits) -> Bool {
        let now = clock.now
        return waiters.contains { effectivePriority($0, now: now) <= priority && canStart($0.priority, limits: limits) }
    }

    private func effectivePriority(_ waiter: Waiter, now: TimeInterval) -> WorkloadPriority {
        let promotions = Int((now - waiter.enqueuedAt) / agingInterval)
        let raw = max(WorkloadPriority.high.rawValue, waiter.priority.rawValue - promotions)
        return WorkloadPriority(rawValue: min(raw, waiter.priority.rawValue)) ?? waiter.priority
    }

    private func drain() {
        let limits = limitsProvider()
        let now = clock.now
        let expiredWaiters = waiters.filter { ($0.deadline ?? .infinity) < now }
        if !expiredWaiters.isEmpty {
            waiters.removeAll { ($0.deadline ?? .infinity) < now }
            for waiter in expiredWaiters {
                expired += 1
                waiter.continuation.resume(throwing: TaskSchedulerError.deadlineExceeded)
            }
        }
        while true {
            var best: (index: Int, rank: WorkloadPriority)?
            for (index, waiter) in waiters.enumerated() where canStart(waiter.priority, limits: limits) {
                let rank = effectivePriority(waiter, now: now)
                guard let current = best else {
                    best = (index, rank)
                    continue
                }
                let incumbent = waiters[current.index]
                let earlierDeadline = (waiter.deadline ?? .infinity) < (incumbent.deadline ?? .infinity)
                if rank < current.rank || (rank == current.rank && earlierDeadline) {
                    best = (index, rank)
                }
            }
            guard let best else { return }
            let waiter = waiters.remove(at: best.index)
            running[waiter.priority, default: 0] += 1
            longestWait = max(longestWait, now - waiter.enqueuedAt)
            waiter.continuation.resume()
        }
    }
}
