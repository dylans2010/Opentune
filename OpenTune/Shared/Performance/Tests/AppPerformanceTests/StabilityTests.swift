import Foundation
import os
import Testing
@testable import AppPerformance

struct SampleFailure: Error, Equatable {}

@Suite struct StabilityTests {
    @Test func breakerOpensAfterRepeatedFailuresAndProbesOnce() {
        var breaker = CircuitBreaker()
        for _ in 0..<2 { breaker.recordFailure(now: 0) }
        do { let allowed = breaker.allowsRequest(now: 0); #expect(allowed) }
        breaker.recordFailure(now: 0)
        #expect(breaker.state == .open(until: 30))
        do { let allowed = breaker.allowsRequest(now: 29); #expect(!allowed) }
        do { let allowed = breaker.allowsRequest(now: 30); #expect(allowed) }
        #expect(breaker.state == .halfOpen)
        do { let allowed = breaker.allowsRequest(now: 30); #expect(!allowed) }
    }

    @Test func failedProbesBackOffExponentiallyUpToACeiling() {
        var breaker = CircuitBreaker(configuration: .init(failureThreshold: 1, baseCooldown: 10, maxCooldown: 35, multiplier: 2))
        breaker.recordFailure(now: 0)
        #expect(breaker.state == .open(until: 10))
        do { let allowed = breaker.allowsRequest(now: 10); #expect(allowed) }
        breaker.recordFailure(now: 10)
        #expect(breaker.state == .open(until: 30))
        do { let allowed = breaker.allowsRequest(now: 30); #expect(allowed) }
        breaker.recordFailure(now: 30)
        #expect(breaker.state == .open(until: 65))
        #expect(breaker.tripCount == 3)
    }

    @Test func successClosesTheBreakerAndResetsBackoff() {
        var breaker = CircuitBreaker(configuration: .init(failureThreshold: 1, baseCooldown: 10))
        breaker.recordFailure(now: 0)
        do { let allowed = breaker.allowsRequest(now: 10); #expect(allowed) }
        breaker.recordSuccess()
        #expect(breaker.state == .closed)
        #expect(breaker.consecutiveFailures == 0)
        breaker.recordFailure(now: 100)
        #expect(breaker.state == .open(until: 110))
    }

    @Test func managerIsolatesAFailingOptionalService() async {
        let clock = ManualClock()
        let manager = ApplicationStabilityManager(clock: clock, launchHealth: LaunchHealthMonitor(store: MemoryLaunchStore(), threshold: 3))
        let opened = OSAllocatedUnfairLock(initialState: [String]())
        manager.onCircuitOpened = { service, _ in opened.withLock { $0.append(service) } }
        let calls = Counter()

        for _ in 0..<5 {
            _ = try? await manager.guarded("concerts") { () -> Int in
                _ = await calls.enter()
                throw SampleFailure()
            }
        }
        #expect(await calls.enter() == 4)
        #expect(opened.withLock { $0 } == ["concerts"])
        await #expect(throws: CircuitOpenError(service: "concerts")) {
            try await manager.guarded("concerts") { 1 }
        }
        #expect(manager.allows("lyrics"))

        clock.advance(31)
        let value = try? await manager.guarded("concerts") { 7 }
        #expect(value == 7)
        #expect(manager.breakerStates()["concerts"] == .closed)
    }

    @Test func cancelledProbeDoesNotCountAsAFailureOrLeaveTheBreakerStuck() async {
        let clock = ManualClock()
        let manager = ApplicationStabilityManager(clock: clock, launchHealth: LaunchHealthMonitor(store: MemoryLaunchStore(), threshold: 3))
        manager.configure("radio", .init(failureThreshold: 1, baseCooldown: 10))
        manager.recordFailure("radio")
        clock.advance(11)
        _ = try? await manager.guarded("radio") { () -> Int in throw CancellationError() }
        #expect(manager.allows("radio"))
    }

    @Test func crashLoopIsDetectedOnlyAfterRepeatedUnstableLaunches() {
        let store = MemoryLaunchStore()
        #expect(!LaunchHealthMonitor(store: store, threshold: 3).isCrashLooping)
        #expect(!LaunchHealthMonitor(store: store, threshold: 3).isCrashLooping)
        #expect(!LaunchHealthMonitor(store: store, threshold: 3).isCrashLooping)
        let fourth = LaunchHealthMonitor(store: store, threshold: 3)
        #expect(fourth.isCrashLooping)
        #expect(fourth.previousUnstableLaunches == 3)
        fourth.markStable()
        #expect(!LaunchHealthMonitor(store: store, threshold: 3).isCrashLooping)
    }

    @Test func corruptLaunchCounterIsTreatedAsHealthy() {
        let store = MemoryLaunchStore()
        store.set(-50, forKey: LaunchHealthMonitor.unstableLaunchesKey)
        let monitor = LaunchHealthMonitor(store: store, threshold: 3)
        #expect(!monitor.isCrashLooping)
        #expect(store.integer(forKey: LaunchHealthMonitor.unstableLaunchesKey) == 1)
    }

    @Test func persistedPlaybackStateIsSanitised() {
        #expect(PersistedStateValidator.index(3, count: 3) == nil)
        #expect(PersistedStateValidator.index(-1, count: 3) == nil)
        #expect(PersistedStateValidator.index(0, count: 0) == nil)
        #expect(PersistedStateValidator.index(2, count: 3) == 2)
        #expect(PersistedStateValidator.clampedIndex(99, count: 4) == 3)
        #expect(PersistedStateValidator.clampedIndex(-4, count: 4) == 0)
        #expect(PersistedStateValidator.clampedIndex(5, count: 0) == 0)
        #expect(PersistedStateValidator.finite(.nan, default: 1) == 1)
        #expect(PersistedStateValidator.finite(.infinity) == 0)
        #expect(PersistedStateValidator.position(-12, duration: 200) == 0)
        #expect(PersistedStateValidator.position(.nan, duration: 200) == 0)
        #expect(PersistedStateValidator.position(450, duration: 200) == 200)
        #expect(PersistedStateValidator.position(90, duration: nil) == 90)
        #expect(PersistedStateValidator.position(90, duration: .nan) == 90)
    }

    @Test func backoffGrowsIsJitteredAndBounded() {
        let policy = BackoffPolicy(maxAttempts: 4, baseDelay: 1, maxDelay: 5, multiplier: 2, jitter: 0.25)
        #expect(policy.delay(afterAttempt: 1, random: 0.5) == 1)
        #expect(policy.delay(afterAttempt: 2, random: 0.5) == 2)
        #expect(policy.delay(afterAttempt: 3, random: 0.5) == 4)
        #expect(policy.delay(afterAttempt: 3, random: 0) == 3)
        #expect(policy.delay(afterAttempt: 3, random: 1) == 5)
        #expect(policy.delay(afterAttempt: 4, random: 0.5) == nil)
        #expect(policy.delay(afterAttempt: 0, random: 0.5) == nil)
        for attempt in 1..<4 {
            for _ in 0..<50 {
                let delay = policy.delay(afterAttempt: attempt) ?? -1
                #expect(delay >= 0.75 && delay <= 6.25)
            }
        }
    }

    @Test func recoveryStopsAfterItsAttemptBudget() async {
        let delays = OSAllocatedUnfairLock(initialState: [TimeInterval]())
        let manager = ResourceRecoveryManager(sleep: { delay in delays.withLock { $0.append(delay) } })
        let attempts = Counter()
        let recovered = await manager.recover("audio.engine", policy: BackoffPolicy(maxAttempts: 3, baseDelay: 1, jitter: 0)) { _ in
            _ = await attempts.enter()
            return false
        }
        #expect(!recovered)
        #expect(await attempts.enter() == 4)
        #expect(delays.withLock { $0 } == [1, 2])
        let record = await manager.record(for: "audio.engine")
        #expect(record.attempts == 3)
        #expect(record.failures == 1)
        #expect(record.lastOutcomeSucceeded == false)
    }

    @Test func recoverySucceedsOnALaterAttemptAndConcurrentCallersShareIt() async {
        let manager = ResourceRecoveryManager(sleep: { _ in })
        let attempts = Counter()
        async let first = manager.recover("audio.engine") { attempt in
            _ = await attempts.enter()
            try? await Task.sleep(for: .milliseconds(5))
            return attempt == 2
        }
        async let second = manager.recover("audio.engine") { _ in
            _ = await attempts.enter()
            return true
        }
        let results = await [first, second]
        #expect(results == [true, true])
        let record = await manager.record(for: "audio.engine")
        #expect(record.recoveries >= 1)
        #expect(record.attempts <= 3)
    }
}

@Suite struct NetworkingTests {
    @Test func identicalConcurrentRequestsShareOneOperation() async throws {
        let coalescer = RequestCoalescer<String, Int>()
        let executions = Counter()
        let gate = Gate()
        let results = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<25 {
                group.addTask {
                    try await coalescer.value(for: "artist:42") {
                        _ = await executions.enter()
                        await gate.wait()
                        return 42
                    }
                }
            }
            _ = await eventually { await coalescer.coalescedCount == 24 }
            await gate.open()
            var values: [Int] = []
            for try await value in group { values.append(value) }
            return values
        }
        #expect(results == Array(repeating: 42, count: 25))
        #expect(await executions.enter() == 2)
        #expect(await coalescer.startedCount == 1)
        #expect(await coalescer.inFlightCount == 0)
    }

    @Test func differentKeysAndLaterRequestsRunIndependently() async throws {
        let coalescer = RequestCoalescer<String, String>()
        #expect(try await coalescer.value(for: "a") { "first" } == "first")
        #expect(try await coalescer.value(for: "a") { "second" } == "second")
        #expect(try await coalescer.value(for: "b") { "other" } == "other")
        #expect(await coalescer.startedCount == 3)
        #expect(await coalescer.coalescedCount == 0)
    }

    @Test func failuresReachEveryWaiterAndAreNotCached() async {
        let coalescer = RequestCoalescer<String, Int>()
        await #expect(throws: SampleFailure.self) {
            try await coalescer.value(for: "k") { throw SampleFailure() }
        }
        #expect(await coalescer.inFlightCount == 0)
        let value = try? await coalescer.value(for: "k") { 5 }
        #expect(value == 5)
    }

    @Test func retriesAreBoundedAndBackOff() async {
        let delays = OSAllocatedUnfairLock(initialState: [TimeInterval]())
        let attempts = Counter()
        await #expect(throws: SampleFailure.self) {
            try await NetworkEfficiencyManager.retrying(
                policy: BackoffPolicy(maxAttempts: 4, baseDelay: 1, maxDelay: 30, multiplier: 2, jitter: 0),
                sleep: { delay in delays.withLock { $0.append(delay) } }
            ) { _ -> Int in
                _ = await attempts.enter()
                throw SampleFailure()
            }
        }
        #expect(await attempts.enter() == 5)
        #expect(delays.withLock { $0 } == [1, 2, 4])
    }

    @Test func nonRetryableErrorsAndCancellationStopImmediately() async {
        let attempts = Counter()
        await #expect(throws: SampleFailure.self) {
            try await NetworkEfficiencyManager.retrying(policy: .standard, isRetryable: { _ in false }, sleep: { _ in }) { _ -> Int in
                _ = await attempts.enter()
                throw SampleFailure()
            }
        }
        #expect(await attempts.enter() == 2)
        let cancelled = Task {
            try await NetworkEfficiencyManager.retrying(policy: .standard, sleep: { _ in }) { _ -> Int in
                throw CancellationError()
            }
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
    }

    @MainActor @Test func networkTransitionsDriveEfficiencyPolicy() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let network = NetworkEfficiencyManager(coordinator: coordinator)
        #expect(network.policy.allowsPrefetch)
        #expect(network.policy.allowsLargeOptionalTransfers)

        network.update(NetworkConditions(isOnline: true, isExpensive: true, isConstrained: false))
        #expect(!network.policy.allowsPrefetch)
        #expect(!network.policy.allowsLargeOptionalTransfers)
        #expect(network.policy.retry.maxAttempts == 3)

        network.update(NetworkConditions(isOnline: true, isExpensive: false, isConstrained: true))
        #expect(network.policy.maxConcurrentOptionalRequests == 1)

        network.update(NetworkConditions(isOnline: false))
        #expect(!network.policy.allowsRequests)
        #expect(network.policy.maxConcurrentOptionalRequests == 0)
        #expect(!coordinator.policy.allowsAutomaticDownloads)

        network.update(NetworkConditions())
        network.update(NetworkConditions())
        #expect(network.lastCameOnlineAt != nil)
        #expect(network.transitionCount == 4)
        #expect(network.policy.allowsPrefetch)
    }
}

@Suite struct StorageTests {
    @Test func storageLevelsFollowAvailableSpace() {
        let configuration = PerformanceConfiguration.standard
        #expect(StorageInspector.level(availableBytes: nil, configuration: configuration) == .normal)
        #expect(StorageInspector.level(availableBytes: 50_000_000_000, configuration: configuration) == .normal)
        #expect(StorageInspector.level(availableBytes: 900_000_000, configuration: configuration) == .low)
        #expect(StorageInspector.level(availableBytes: 100_000_000, configuration: configuration) == .critical)
        #expect((StorageInspector.availableBytes() ?? 0) > 0)
    }

    @Test func onlyAbandonedTemporaryItemsAreRemoved() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = FileManager.default
        let old = Date().addingTimeInterval(-10 * 86_400)

        let staleFile = directory.appendingPathComponent("stale.tmp")
        try Data(count: 4_096).write(to: staleFile)
        try manager.setAttributes([.modificationDate: old], ofItemAtPath: staleFile.path)

        let freshFile = directory.appendingPathComponent("fresh.tmp")
        try Data(count: 1_024).write(to: freshFile)

        let staleFolder = directory.appendingPathComponent("stale-folder", isDirectory: true)
        try manager.createDirectory(at: staleFolder, withIntermediateDirectories: true)
        let staleChild = staleFolder.appendingPathComponent("part.bin")
        try Data(count: 2_048).write(to: staleChild)
        try manager.setAttributes([.modificationDate: old], ofItemAtPath: staleChild.path)
        try manager.setAttributes([.modificationDate: old], ofItemAtPath: staleFolder.path)

        let activeFolder = directory.appendingPathComponent("active-folder", isDirectory: true)
        try manager.createDirectory(at: activeFolder, withIntermediateDirectories: true)
        try Data(count: 512).write(to: activeFolder.appendingPathComponent("in-progress.bin"))
        try manager.setAttributes([.modificationDate: old], ofItemAtPath: activeFolder.path)

        let result = StorageInspector.removeAbandonedItems(in: directory, olderThan: 3 * 86_400)
        #expect(result.removedFiles == 2)
        #expect(result.reclaimedBytes >= 6_144)
        #expect(!manager.fileExists(atPath: staleFile.path))
        #expect(!manager.fileExists(atPath: staleFolder.path))
        #expect(manager.fileExists(atPath: freshFile.path))
        #expect(manager.fileExists(atPath: activeFolder.appendingPathComponent("in-progress.bin").path))
    }

    @Test func cleaningAMissingDirectoryIsHarmless() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(StorageInspector.removeAbandonedItems(in: missing, olderThan: 1) == TemporaryCleanupResult())
    }

    @MainActor @Test func lowStorageStopsAutomaticDownloadsAndIsReported() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let available = OSAllocatedUnfairLock(initialState: Int64(50_000_000_000))
        let storage = StorageOptimizationManager(coordinator: coordinator) { available.withLock { $0 } }
        var reported: [StorageLevel] = []
        storage.onLevelChange = { level, _ in reported.append(level) }
        #expect(await storage.refresh() == .normal)
        available.withLock { $0 = 500_000_000 }
        #expect(await storage.refresh() == .low)
        #expect(!coordinator.policy.allowsAutomaticDownloads)
        available.withLock { $0 = 10_000_000 }
        #expect(await storage.refresh() == .critical)
        #expect(coordinator.policy.downloadConcurrencyCap == 0)
        #expect(reported == [.low, .critical])
    }

    @Test func writeWindowGrowsWithWriteCostAndStaysBounded() {
        let window = WriteCoalescingWindow()
        #expect(window.delay(lastWriteDuration: nil) == 0.08)
        #expect(window.delay(lastWriteDuration: 0.005) == 0.08)
        #expect(window.delay(lastWriteDuration: 0.1) == 0.4)
        #expect(window.delay(lastWriteDuration: 3) == 1)
        #expect(window.delay(lastWriteDuration: .nan) == 0.08)
        #expect(window.delay(lastWriteDuration: -1) == 0.08)
    }

    @Test func persistenceStatisticsAreBoundedAndFlagSlowWrites() {
        let manager = DatabasePerformanceManager(slowThreshold: 0.2)
        let slow = OSAllocatedUnfairLock(initialState: [String]())
        manager.onSlowOperation = { store, _ in slow.withLock { $0.append(store) } }
        for index in 0..<500 {
            manager.record(store: "library", seconds: index == 499 ? 0.5 : 0.01, bytes: 1_000, succeeded: index != 3)
        }
        manager.record(store: "library", seconds: .nan)
        let stats = manager.snapshot()["library"]
        #expect(stats?.count == 500)
        #expect(stats?.failures == 1)
        #expect(stats?.recentSeconds.count == 64)
        #expect(stats?.maxSeconds == 0.5)
        #expect(stats?.totalBytes == 500_000)
        #expect(abs((stats?.p95Seconds ?? 0) - 0.01) < 0.0001)
        #expect(slow.withLock { $0 } == ["library"])
    }

    @Test func measureRecordsFailuresWithoutSwallowingThem() {
        let manager = DatabasePerformanceManager()
        #expect(manager.measure(store: "stats") { 5 } == 5)
        #expect(throws: SampleFailure.self) {
            try manager.measure(store: "stats") { throw SampleFailure() }
        }
        let stats = manager.snapshot()["stats"]
        #expect(stats?.count == 2)
        #expect(stats?.failures == 1)
    }
}
