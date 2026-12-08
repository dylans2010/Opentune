import Foundation
import Testing
@testable import AppPerformance

@Suite struct SchedulerTests {
    private func makeScheduler(
        _ box: LimitsBox,
        clock: ManualClock = ManualClock(),
        configure: (inout PerformanceConfiguration) -> Void = { _ in }
    ) -> IntelligentTaskScheduler {
        var configuration = PerformanceConfiguration.standard
        configure(&configuration)
        return IntelligentTaskScheduler(configuration: configuration, clock: clock) { box.limits }
    }

    private func block(_ scheduler: IntelligentTaskScheduler, priority: WorkloadPriority = .normal) async -> Gate {
        let gate = Gate()
        Task { try? await scheduler.run(priority: priority) { await gate.wait() } }
        _ = await eventually { await scheduler.diagnostics().totalRunning == 1 }
        return gate
    }

    private func enqueue(
        _ scheduler: IntelligentTaskScheduler,
        _ priority: WorkloadPriority,
        label: String,
        into recorder: Recorder<String>,
        expectedQueued: Int
    ) async {
        Task {
            try? await scheduler.run(priority: priority) { await recorder.append(label) }
        }
        _ = await eventually { await scheduler.diagnostics().totalQueued == expectedQueued }
    }

    @Test func higherPriorityWorkRunsFirst() async {
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1))
        let recorder = Recorder<String>()
        let gate = await block(scheduler)
        await enqueue(scheduler, .discretionary, label: "discretionary", into: recorder, expectedQueued: 1)
        await enqueue(scheduler, .low, label: "low", into: recorder, expectedQueued: 2)
        await enqueue(scheduler, .normal, label: "normal", into: recorder, expectedQueued: 3)
        await gate.open()
        #expect(await eventually { await recorder.values.count == 3 })
        #expect(await recorder.values == ["normal", "low", "discretionary"])
    }

    @Test func criticalWorkNeverWaits() async throws {
        let scheduler = makeScheduler(LimitsBox(total: 0, high: 0, normal: 0, low: 0, discretionary: 0))
        let value = try await scheduler.run(priority: .critical) { 42 }
        #expect(value == 42)
        #expect(await scheduler.diagnostics().peakQueueDepth == 0)
    }

    @Test func criticalWorkIsNotBlockedByDiscretionaryBacklog() async throws {
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1))
        let recorder = Recorder<String>()
        let gate = await block(scheduler, priority: .discretionary)
        await enqueue(scheduler, .discretionary, label: "queued", into: recorder, expectedQueued: 1)
        try await scheduler.run(priority: .critical) { await recorder.append("critical") }
        #expect(await recorder.values == ["critical"])
        await gate.open()
    }

    @Test func concurrencyNeverExceedsLimits() async {
        let scheduler = makeScheduler(LimitsBox(total: 3, normal: 2, low: 2, discretionary: 1))
        let peak = Recorder<Int>()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<40 {
                let priority: WorkloadPriority = [.normal, .low, .discretionary][index % 3]
                group.addTask {
                    try? await scheduler.run(priority: priority) {
                        let snapshot = await scheduler.diagnostics()
                        await peak.append(snapshot.totalRunning)
                        #expect(snapshot.running[.normal, default: 0] <= 2)
                        #expect(snapshot.running[.low, default: 0] <= 2)
                        #expect(snapshot.running[.discretionary, default: 0] <= 1)
                        try? await Task.sleep(for: .milliseconds(1))
                    }
                }
            }
        }
        let values = await peak.values
        #expect(values.count == 40)
        #expect(values.max() ?? 0 <= 3)
        #expect(await scheduler.diagnostics().completed == 40)
    }

    @Test func waitingWorkIsPromotedSoItCannotStarve() async {
        let clock = ManualClock()
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1), clock: clock) {
            $0.schedulerAgingInterval = 10
        }
        let recorder = Recorder<String>()
        let gate = await block(scheduler)
        await enqueue(scheduler, .discretionary, label: "aged", into: recorder, expectedQueued: 1)
        clock.advance(35)
        await enqueue(scheduler, .normal, label: "fresh", into: recorder, expectedQueued: 2)
        await gate.open()
        #expect(await eventually { await recorder.values.count == 2 })
        #expect(await recorder.values == ["aged", "fresh"])
        #expect(await scheduler.diagnostics().longestWaitSeconds >= 35)
    }

    @Test func agingNeverOverridesPolicySuspension() async {
        let clock = ManualClock()
        let box = LimitsBox(total: 2, normal: 1, low: 1, discretionary: 0)
        let scheduler = makeScheduler(box, clock: clock) { $0.schedulerAgingInterval = 1 }
        let recorder = Recorder<String>()
        await enqueue(scheduler, .discretionary, label: "suspended", into: recorder, expectedQueued: 1)
        clock.advance(1_000)
        await scheduler.policyDidChange()
        #expect(await recorder.values.isEmpty)
        box.set(.discretionary, 1)
        await scheduler.policyDidChange()
        #expect(await eventually { await recorder.values == ["suspended"] })
    }

    @Test func fullQueuesRejectInsteadOfGrowing() async {
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1)) {
            $0.schedulerQueueLimits[.discretionary] = 2
        }
        let recorder = Recorder<String>()
        let gate = await block(scheduler)
        await enqueue(scheduler, .discretionary, label: "a", into: recorder, expectedQueued: 1)
        await enqueue(scheduler, .discretionary, label: "b", into: recorder, expectedQueued: 2)
        await #expect(throws: TaskSchedulerError.queueFull(.discretionary)) {
            try await scheduler.run(priority: .discretionary) {}
        }
        let diagnostics = await scheduler.diagnostics()
        #expect(diagnostics.rejected == 1)
        #expect(diagnostics.totalQueued == 2)
        await gate.open()
    }

    @Test func expiredDeadlinesAreDroppedBeforeRunning() async {
        let clock = ManualClock()
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1), clock: clock)
        let gate = await block(scheduler)
        let ran = Recorder<String>()
        let waiter = Task { () -> TaskSchedulerError? in
            do {
                try await scheduler.run(priority: .low, deadline: 5) { await ran.append("ran") }
                return nil
            } catch {
                return error as? TaskSchedulerError
            }
        }
        _ = await eventually { await scheduler.diagnostics().totalQueued == 1 }
        clock.advance(10)
        await gate.open()
        #expect(await waiter.value == .deadlineExceeded)
        #expect(await ran.values.isEmpty)
        #expect(await scheduler.diagnostics().expired == 1)
    }

    @Test func earlierDeadlineWinsAtEqualPriority() async {
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1))
        let recorder = Recorder<String>()
        let gate = await block(scheduler)
        Task { try? await scheduler.run(priority: .low, deadline: 500) { await recorder.append("later") } }
        _ = await eventually { await scheduler.diagnostics().totalQueued == 1 }
        Task { try? await scheduler.run(priority: .low, deadline: 50) { await recorder.append("sooner") } }
        _ = await eventually { await scheduler.diagnostics().totalQueued == 2 }
        await gate.open()
        #expect(await eventually { await recorder.values.count == 2 })
        #expect(await recorder.values == ["sooner", "later"])
    }

    @Test func cancellingAWaiterRemovesItFromTheQueue() async {
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1))
        let gate = await block(scheduler)
        let ran = Recorder<String>()
        let waiter = Task {
            do {
                try await scheduler.run(priority: .low) { await ran.append("ran") }
                return false
            } catch {
                return error is CancellationError
            }
        }
        _ = await eventually { await scheduler.diagnostics().totalQueued == 1 }
        waiter.cancel()
        #expect(await waiter.value)
        let diagnostics = await scheduler.diagnostics()
        #expect(diagnostics.totalQueued == 0)
        #expect(diagnostics.cancelled == 1)
        await gate.open()
        #expect(await ran.values.isEmpty)
    }

    @Test func cancellationPropagatesIntoRunningWork() async {
        let scheduler = makeScheduler(LimitsBox(total: 2, normal: 2, low: 1, discretionary: 1))
        let observed = Recorder<Bool>()
        let started = Gate()
        let task = Task {
            try? await scheduler.run(priority: .normal) {
                await started.open()
                while !Task.isCancelled { await Task.yield() }
                await observed.append(Task.isCancelled)
            }
        }
        await started.wait()
        task.cancel()
        await task.value
        #expect(await observed.values == [true])
        #expect(await scheduler.diagnostics().totalRunning == 0)
    }

    @Test func keyedSubmissionsAreDeduplicated() async {
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1))
        let gate = Gate()
        let runs = Recorder<Int>()
        let first = await scheduler.submit(key: "rebuild", priority: .low) {
            await runs.append(1)
            await gate.wait()
        }
        let second = await scheduler.submit(key: "rebuild", priority: .low) { await runs.append(2) }
        #expect(first)
        #expect(!second)
        #expect(await scheduler.isScheduled(key: "rebuild"))
        await gate.open()
        #expect(await eventually { await !scheduler.isScheduled(key: "rebuild") })
        #expect(await runs.values == [1])
        #expect(await scheduler.diagnostics().coalesced == 1)
    }

    @Test func replacingAKeyCancelsTheObsoleteOperation() async {
        let scheduler = makeScheduler(LimitsBox(total: 2, normal: 2, low: 2, discretionary: 1))
        let outcome = Recorder<String>()
        let started = Gate()
        await scheduler.submit(key: "search", priority: .normal) {
            await started.open()
            while !Task.isCancelled { await Task.yield() }
            await outcome.append("obsolete cancelled")
        }
        await started.wait()
        await scheduler.submit(key: "search", priority: .normal, replaceExisting: true) {
            await outcome.append("replacement ran")
        }
        #expect(await eventually { await outcome.values.count == 2 })
        #expect(Set(await outcome.values) == ["obsolete cancelled", "replacement ran"])
    }

    @Test func keyedBacklogIsBounded() async {
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1)) {
            $0.schedulerQueueLimits[.discretionary] = 3
        }
        let gate = Gate()
        var accepted = 0
        for index in 0..<50 {
            if await scheduler.submit(key: "job-\(index)", priority: .discretionary, operation: { await gate.wait() }) {
                accepted += 1
            }
        }
        #expect(accepted == 3)
        #expect(await scheduler.diagnostics().rejected == 47)
        await gate.open()
    }

    @Test func cancelAllStopsLowPriorityWorkOnly() async {
        let scheduler = makeScheduler(LimitsBox(total: 1, normal: 1, low: 1, discretionary: 1))
        let recorder = Recorder<String>()
        let gate = await block(scheduler)
        await enqueue(scheduler, .discretionary, label: "discretionary", into: recorder, expectedQueued: 1)
        await enqueue(scheduler, .normal, label: "normal", into: recorder, expectedQueued: 2)
        await scheduler.cancelAll(atOrBelow: .low)
        #expect(await scheduler.diagnostics().totalQueued == 1)
        await gate.open()
        #expect(await eventually { await recorder.values == ["normal"] })
    }

    @Test func boundedForEachRespectsWidthAndVisitsEverything() async {
        let active = Recorder<Int>()
        let counter = Counter()
        await ConcurrencyResourceManager.forEach(Array(0..<200), maxConcurrent: 4) { _ in
            let now = await counter.enter()
            await active.append(now)
            await Task.yield()
            await counter.leave()
        }
        let values = await active.values
        #expect(values.count == 200)
        #expect(values.max() ?? 0 <= 4)
    }

    @Test func boundedMapPreservesOrder() async {
        let input = Array(0..<500)
        let output = await ConcurrencyResourceManager.map(input, maxConcurrent: 6) { $0 * 2 }
        #expect(output == input.map { $0 * 2 })
    }

    @Test func schedulerThroughputForTenThousandOperations() async {
        let scheduler = makeScheduler(LimitsBox(total: 6, normal: 4, low: 2, discretionary: 1))
        let started = Date()
        await ConcurrencyResourceManager.forEach(Array(0..<10_000), maxConcurrent: 32) { index in
            _ = try? await scheduler.run(priority: index.isMultiple(of: 3) ? .low : .normal) { index }
        }
        let elapsed = Date().timeIntervalSince(started)
        let diagnostics = await scheduler.diagnostics()
        #expect(diagnostics.completed == 10_000)
        #expect(diagnostics.peakQueueDepth <= 32)
        #expect(elapsed < 10)
    }
}

actor Counter {
    private var value = 0

    func enter() -> Int {
        value += 1
        return value
    }

    func leave() { value -= 1 }
}
