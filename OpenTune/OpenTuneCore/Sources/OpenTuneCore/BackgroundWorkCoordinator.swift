import Foundation

public enum BackgroundWorkPriority: Int, Comparable, CaseIterable, Codable, Sendable {
    case activePlayback = 1
    case userInteraction = 2
    case userRequested = 3
    case visibleContent = 4
    case upcomingPlayback = 5
    case backgroundRefresh = 6
    case aiAndTranslation = 7
    case maintenance = 8

    public static func < (lhs: BackgroundWorkPriority, rhs: BackgroundWorkPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum BackgroundWorkLane: String, CaseIterable, Codable, Sendable {
    case playback
    case visibleUI
    case catalog
    case artwork
    case downloads
    case transfers
    case intelligence
    case lyrics
    case vocalSeparation
    case maintenance
}

public struct BackgroundResourcePolicy: Equatable, Sendable {
    public var laneLimits: [BackgroundWorkLane: Int]
    public var allowsAutomaticPrefetch: Bool
    public var allowsHeavyBackgroundAI: Bool
    public var holdsDeferrableWork: Bool
    public var downloadConcurrencyCap: Int?

    public init(
        laneLimits: [BackgroundWorkLane: Int] = [:],
        allowsAutomaticPrefetch: Bool = true,
        allowsHeavyBackgroundAI: Bool = true,
        holdsDeferrableWork: Bool = false,
        downloadConcurrencyCap: Int? = nil
    ) {
        self.laneLimits = laneLimits
        self.allowsAutomaticPrefetch = allowsAutomaticPrefetch
        self.allowsHeavyBackgroundAI = allowsHeavyBackgroundAI
        self.holdsDeferrableWork = holdsDeferrableWork
        self.downloadConcurrencyCap = downloadConcurrencyCap
    }

    public static let unrestricted = BackgroundResourcePolicy()
}

public struct BackgroundSystemConditions: Equatable, Sendable {
    public var isPlaybackActive: Bool
    public var isPlaybackStarting: Bool
    public var isUserInteracting: Bool
    public var isMemoryPressured: Bool
    public var isLowPowerModeEnabled: Bool
    public var thermalStateRaw: Int
    public var isOnline: Bool
    public var isConstrainedNetwork: Bool
    public var downloadConcurrencyCap: Int?
    /// Set by the CPU safeguard when the app stays under heavy CPU load. It
    /// pauses optional lanes so the system watchdog never ends the app.
    public var isCPUPressured: Bool

    public init(
        isPlaybackActive: Bool = false,
        isPlaybackStarting: Bool = false,
        isUserInteracting: Bool = false,
        isMemoryPressured: Bool = false,
        isLowPowerModeEnabled: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
        thermalStateRaw: Int = ProcessInfo.processInfo.thermalState.rawValue,
        isOnline: Bool = true,
        isConstrainedNetwork: Bool = false,
        isCPUPressured: Bool = false
    ) {
        self.isPlaybackActive = isPlaybackActive
        self.isPlaybackStarting = isPlaybackStarting
        self.isUserInteracting = isUserInteracting
        self.isMemoryPressured = isMemoryPressured
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.thermalStateRaw = thermalStateRaw
        self.isOnline = isOnline
        self.isConstrainedNetwork = isConstrainedNetwork
        self.isCPUPressured = isCPUPressured
    }

    public var isThermallyConstrained: Bool {
        thermalStateRaw >= ProcessInfo.ThermalState.serious.rawValue
    }

    public var shouldThrottleBackgroundWork: Bool {
        isMemoryPressured || isLowPowerModeEnabled || isThermallyConstrained || isCPUPressured
    }
}

public struct BackgroundWorkDiagnostics: Equatable, Sendable {
    public var activeByLane: [BackgroundWorkLane: Int]
    public var queuedCount: Int
    public var completedCount: Int
    public var cancelledCount: Int
    public var conditions: BackgroundSystemConditions

    public var totalActiveCount: Int {
        activeByLane.values.reduce(0, +)
    }
}

public actor BackgroundWorkCoordinator {
    public static let shared = BackgroundWorkCoordinator()

    private struct Waiter {
        let id: UUID
        let lane: BackgroundWorkLane
        let priority: BackgroundWorkPriority
        let sequence: UInt64
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var conditions = BackgroundSystemConditions()
    private var resourcePolicy = BackgroundResourcePolicy.unrestricted
    private var activeByLane: [BackgroundWorkLane: Int] = [:]
    private var waiters: [Waiter] = []
    private var conditionSubscribers: [UUID: AsyncStream<BackgroundSystemConditions>.Continuation] = [:]
    private var registeredTasks: [String: (id: UUID, lane: BackgroundWorkLane, task: Task<Void, Never>)] = [:]
    private var sequence: UInt64 = 0
    private var completedCount = 0
    private var cancelledCount = 0
    private var playbackStartupResetTask: Task<Void, Never>?
    private var interactionResetTask: Task<Void, Never>?

    public init() {}

    public func currentConditions() -> BackgroundSystemConditions {
        refreshProcessConditions()
        return conditions
    }

    public func conditionUpdates() -> AsyncStream<BackgroundSystemConditions> {
        let id = UUID()
        let current = conditions
        return AsyncStream { continuation in
            continuation.yield(current)
            conditionSubscribers[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeConditionSubscriber(id: id) }
            }
        }
    }

    private func publishConditions() {
        for continuation in conditionSubscribers.values {
            continuation.yield(conditions)
        }
    }

    private func removeConditionSubscriber(id: UUID) {
        conditionSubscribers.removeValue(forKey: id)
    }

    public func diagnostics() -> BackgroundWorkDiagnostics {
        refreshProcessConditions()
        return BackgroundWorkDiagnostics(
            activeByLane: activeByLane,
            queuedCount: waiters.count,
            completedCount: completedCount,
            cancelledCount: cancelledCount,
            conditions: conditions
        )
    }

    public func setPlaybackState(active: Bool, starting: Bool = false) {
        conditions.isPlaybackActive = active
        defer { publishConditions() }
        conditions.isPlaybackStarting = starting
        playbackStartupResetTask?.cancel()
        if starting {
            playbackStartupResetTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                await self?.clearPlaybackStarting()
            }
        }
        resumeEligibleWaiters()
    }

    private func clearPlaybackStarting() {
        guard conditions.isPlaybackStarting else { return }
        conditions.isPlaybackStarting = false
        publishConditions()
        resumeEligibleWaiters()
    }

    public func noteUserInteraction() {
        conditions.isUserInteracting = true
        interactionResetTask?.cancel()
        interactionResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            await self?.clearUserInteraction()
        }
    }

    private func clearUserInteraction() {
        conditions.isUserInteracting = false
        resumeEligibleWaiters()
    }

    public func applyResourcePolicy(_ policy: BackgroundResourcePolicy) {
        guard policy != resourcePolicy else { return }
        resourcePolicy = policy
        conditions.downloadConcurrencyCap = policy.downloadConcurrencyCap
        publishConditions()
        resumeEligibleWaiters()
    }

    public func currentResourcePolicy() -> BackgroundResourcePolicy {
        resourcePolicy
    }

    public func setNetworkState(online: Bool, constrained: Bool) {
        conditions.isOnline = online
        conditions.isConstrainedNetwork = constrained
        publishConditions()
        resumeEligibleWaiters()
    }

    public func handleMemoryPressure(active: Bool) {
        conditions.isMemoryPressured = active
        publishConditions()
        if active {
            cancelLane(.artwork)
            cancelLane(.intelligence)
            cancelLane(.maintenance)
        } else {
            resumeEligibleWaiters()
        }
    }

    public func shouldAllowAutomaticPrefetch() -> Bool {
        refreshProcessConditions()
        if conditions.isMemoryPressured || conditions.isLowPowerModeEnabled || conditions.isThermallyConstrained || conditions.isCPUPressured {
            return false
        }
        if !conditions.isOnline || conditions.isConstrainedNetwork {
            return false
        }
        return resourcePolicy.allowsAutomaticPrefetch
    }

    public func shouldAllowHeavyBackgroundAI() -> Bool {
        refreshProcessConditions()
        if conditions.isMemoryPressured || conditions.isThermallyConstrained || conditions.isCPUPressured {
            return false
        }
        return !conditions.isLowPowerModeEnabled && resourcePolicy.allowsHeavyBackgroundAI
    }

    /// CPU safeguard hook: pauses optional work and cancels running optional
    /// tasks immediately while the app is over its CPU budget.
    public func handleCPUPressure(active: Bool) {
        guard conditions.isCPUPressured != active else { return }
        conditions.isCPUPressured = active
        publishConditions()
        if active {
            cancelLane(.intelligence)
            cancelLane(.lyrics)
            cancelLane(.vocalSeparation)
            cancelLane(.maintenance)
            cancelLane(.artwork)
        } else {
            resumeEligibleWaiters()
        }
    }

    public func schedule(
        key: String,
        lane: BackgroundWorkLane,
        priority: BackgroundWorkPriority,
        replaceExisting: Bool = true,
        operation: @Sendable @escaping () async -> Void
    ) {
        if let existing = registeredTasks[key] {
            if !replaceExisting { return }
            existing.task.cancel()
            registeredTasks[key] = nil
        }
        let id = UUID()
        let taskPriority = Self.taskPriority(for: priority)
        let task = Task(priority: taskPriority) { [weak self] in
            guard let self else { return }
            _ = await self.run(lane: lane, priority: priority) {
                guard !Task.isCancelled else { return }
                await operation()
            }
            await self.clearRegisteredTask(key: key, id: id)
        }
        registeredTasks[key] = (id, lane, task)
    }

    public func cancel(key: String) {
        if let entry = registeredTasks.removeValue(forKey: key) {
            entry.task.cancel()
            cancelledCount += 1
        }
    }

    public func cancelLane(_ lane: BackgroundWorkLane) {
        let keys = registeredTasks.filter { $0.value.lane == lane }.map(\.key)
        for key in keys {
            if let entry = registeredTasks.removeValue(forKey: key) {
                entry.task.cancel()
                cancelledCount += 1
            }
        }
        var remaining: [Waiter] = []
        for waiter in waiters {
            if waiter.lane == lane {
                waiter.continuation.resume(returning: false)
                cancelledCount += 1
            } else {
                remaining.append(waiter)
            }
        }
        waiters = remaining
    }

    public func run<T: Sendable>(
        lane: BackgroundWorkLane,
        priority: BackgroundWorkPriority,
        operation: @Sendable () async throws -> T
    ) async rethrows -> T {
        let acquired = await acquireSlot(lane: lane, priority: priority)
        defer {
            if acquired {
                releaseSlot(lane: lane)
            }
        }
        if priority >= .backgroundRefresh {
            await Task.yield()
        }
        return try await operation()
    }

    private func clearRegisteredTask(key: String, id: UUID) {
        guard registeredTasks[key]?.id == id else { return }
        registeredTasks.removeValue(forKey: key)
    }

    private func acquireSlot(lane: BackgroundWorkLane, priority: BackgroundWorkPriority) async -> Bool {
        refreshProcessConditions()
        if priority <= .userInteraction {
            activeByLane[lane, default: 0] += 1
            return true
        }
        if canStartImmediately(lane: lane, priority: priority) {
            activeByLane[lane, default: 0] += 1
            return true
        }
        let waiterID = UUID()
        sequence &+= 1
        let seq = sequence
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                waiters.append(Waiter(id: waiterID, lane: lane, priority: priority, sequence: seq, continuation: continuation))
                waiters.sort {
                    $0.priority != $1.priority ? $0.priority < $1.priority : $0.sequence < $1.sequence
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waiterID) }
        }
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let waiter = waiters.remove(at: idx)
            cancelledCount += 1
            waiter.continuation.resume(returning: false)
        }
    }

    private func releaseSlot(lane: BackgroundWorkLane) {
        let current = activeByLane[lane, default: 0]
        if current <= 1 {
            activeByLane.removeValue(forKey: lane)
        } else {
            activeByLane[lane] = current - 1
        }
        completedCount += 1
        resumeEligibleWaiters()
    }

    private func resumeEligibleWaiters() {
        refreshProcessConditions()
        guard !waiters.isEmpty else { return }
        var index = 0
        while index < waiters.count {
            let candidate = waiters[index]
            if canStartImmediately(lane: candidate.lane, priority: candidate.priority) {
                waiters.remove(at: index)
                activeByLane[candidate.lane, default: 0] += 1
                candidate.continuation.resume(returning: true)
            } else {
                index += 1
            }
        }
    }

    private func canStartImmediately(lane: BackgroundWorkLane, priority: BackgroundWorkPriority) -> Bool {
        if conditions.isPlaybackStarting && priority >= .backgroundRefresh {
            return false
        }
        if conditions.isCPUPressured && priority >= .backgroundRefresh {
            return false
        }
        if (conditions.isUserInteracting || resourcePolicy.holdsDeferrableWork) && priority >= .aiAndTranslation {
            return false
        }
        let current = activeByLane[lane, default: 0]
        return current < limit(for: lane, priority: priority)
    }

    private func limit(for lane: BackgroundWorkLane, priority: BackgroundWorkPriority) -> Int {
        let builtIn = builtInLimit(for: lane, priority: priority)
        guard let cap = resourcePolicy.laneLimits[lane] else { return builtIn }
        let capped = min(builtIn, max(0, cap))
        return priority < .aiAndTranslation ? max(capped, min(builtIn, 1)) : capped
    }

    private func builtInLimit(for lane: BackgroundWorkLane, priority: BackgroundWorkPriority) -> Int {
        let throttled = conditions.shouldThrottleBackgroundWork
        let cpuPressed = conditions.isCPUPressured
        switch lane {
        case .playback, .visibleUI:
            return 8
        case .catalog:
            return cpuPressed ? 1 : (throttled ? 2 : 4)
        case .artwork:
            return cpuPressed ? 1 : (throttled ? 2 : 6)
        case .downloads:
            return throttled ? 1 : 2
        case .transfers:
            return cpuPressed ? 1 : (throttled ? 2 : 4)
        case .intelligence:
            if conditions.isMemoryPressured || cpuPressed { return 0 }
            return (throttled || conditions.isPlaybackActive) ? 1 : 2
        case .lyrics:
            return cpuPressed ? 0 : (throttled ? 1 : 2)
        case .vocalSeparation:
            if conditions.isMemoryPressured || cpuPressed { return 0 }
            return 1
        case .maintenance:
            return cpuPressed ? 0 : 1
        }
    }

    private func refreshProcessConditions() {
        let wasThrottled = conditions.shouldThrottleBackgroundWork
        conditions.isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
        conditions.thermalStateRaw = ProcessInfo.processInfo.thermalState.rawValue
        if wasThrottled != conditions.shouldThrottleBackgroundWork {
            publishConditions()
        }
    }

    private static func taskPriority(for priority: BackgroundWorkPriority) -> TaskPriority {
        switch priority {
        case .activePlayback, .userInteraction, .userRequested:
            return .userInitiated
        case .visibleContent, .upcomingPlayback:
            return .medium
        case .backgroundRefresh, .aiAndTranslation:
            return .utility
        case .maintenance:
            return .background
        }
    }
}
