import Foundation
import os
import Testing
@testable import AppPerformance

@MainActor @Suite struct StartupTests {
    private func makeScheduler(_ coordinator: PerformanceCoordinator) -> IntelligentTaskScheduler {
        IntelligentTaskScheduler { [coordinator] in coordinator.currentPolicy.concurrency }
    }

    @Test func stagesRunInOrderAfterTheFirstFrameAndRespectDependencies() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let startup = StartupOptimizationManager(scheduler: makeScheduler(coordinator), staggerInterval: 0)
        var order: [String] = []
        var finished: [StartupStage] = []
        startup.onStageFinished = { finished.append($0) }
        startup.register("maintenance", stage: .opportunistic) { order.append("maintenance") }
        startup.register("index", stage: .deferred, dependsOn: ["warm"]) { order.append("index") }
        startup.register("warm", stage: .deferred) { order.append("warm") }
        startup.register("restore", stage: .firstUsableInterface, optional: false) { order.append("restore") }
        startup.register("restore", stage: .deferred) { order.append("duplicate") }

        startup.markEssentialComplete()
        #expect(order.isEmpty)
        let now = Date()
        startup.markFirstFrame(processStart: now.addingTimeInterval(-0.5), prewarmed: false, now: now)
        startup.markFirstFrame()
        await startup.waitUntilFinished()

        #expect(order == ["restore", "warm", "index", "maintenance"])
        #expect(finished == [.firstUsableInterface, .deferred, .opportunistic])
        #expect(startup.taskRecords.allSatisfy { $0.outcome == .completed && $0.milliseconds != nil })
        #expect(startup.essentialMilliseconds != nil)
        let launch = startup.processLaunchMilliseconds ?? 0
        #expect(abs(launch - 500) < 0.01)
    }

    @Test func prewarmedLaunchesDoNotReportAProcessLaunchDuration() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let startup = StartupOptimizationManager(scheduler: makeScheduler(coordinator), staggerInterval: 0)
        startup.markFirstFrame(processStart: Date().addingTimeInterval(-900), prewarmed: true)
        #expect(startup.processLaunchMilliseconds == nil)
        #expect(startup.firstFrameMilliseconds != nil)
    }

    @Test func safeModeSkipsOptionalServicesButKeepsRequiredOnes() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let startup = StartupOptimizationManager(scheduler: makeScheduler(coordinator), safeMode: true, staggerInterval: 0)
        var order: [String] = []
        startup.register("session", stage: .firstUsableInterface, optional: false) { order.append("session") }
        startup.register("experience", stage: .deferred) { order.append("experience") }
        startup.register("spotlight", stage: .opportunistic) { order.append("spotlight") }
        startup.markFirstFrame()
        await startup.waitUntilFinished()
        #expect(order == ["session"])
        #expect(startup.taskRecords.map(\.outcome) == [.completed, .skippedSafeMode, .skippedSafeMode])
    }

    @Test func deferredWorkWaitsWhileThePolicyDisallowsIt() async {
        let coordinator = PerformanceCoordinator(initialState: makeState { $0.thermal = .serious })
        let scheduler = makeScheduler(coordinator)
        let startup = StartupOptimizationManager(scheduler: scheduler, staggerInterval: 0)
        var order: [String] = []
        startup.register("interface", stage: .firstUsableInterface) { order.append("interface") }
        startup.register("index", stage: .deferred) { order.append("index") }
        startup.markFirstFrame()
        #expect(await eventually { await scheduler.diagnostics().totalQueued == 1 })
        #expect(order == ["interface"])
        coordinator.update { $0.thermal = .nominal }
        await scheduler.policyDidChange()
        await startup.waitUntilFinished()
        #expect(order == ["interface", "index"])
    }

    @Test func dependencyCyclesAndUnknownDependenciesCannotStallStartup() {
        let order = StartupOptimizationManager.executionOrder(
            ids: ["a", "b", "c", "d"],
            dependencies: ["a": ["b"], "b": ["a"], "c": ["missing"], "d": ["c"]]
        )
        #expect(Set(order) == ["a", "b", "c", "d"])
        #expect(order.count == 4)
        #expect(order.firstIndex(of: "c")! < order.firstIndex(of: "d")!)
    }

    @Test func cancellingStartupLeavesPendingWorkUnrun() async {
        let coordinator = PerformanceCoordinator(initialState: makeState { $0.thermal = .critical })
        let startup = StartupOptimizationManager(scheduler: makeScheduler(coordinator), staggerInterval: 0)
        var ran = false
        startup.register("index", stage: .deferred) { ran = true }
        startup.markFirstFrame()
        try? await Task.sleep(for: .milliseconds(20))
        startup.cancelPendingWork()
        await startup.waitUntilFinished()
        #expect(!ran)
    }

    @Test func schedulingOneThousandStartupTasksIsFast() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let startup = StartupOptimizationManager(scheduler: makeScheduler(coordinator), staggerInterval: 0)
        var count = 0
        for index in 0..<1_000 {
            startup.register("task-\(index)", stage: .deferred, dependsOn: index > 0 ? ["task-\(index - 1)"] : []) { count += 1 }
        }
        let started = Date()
        startup.markFirstFrame()
        await startup.waitUntilFinished()
        #expect(count == 1_000)
        #expect(Date().timeIntervalSince(started) < 5)
    }

    @Test func processStartDateIsAvailableAndInThePast() {
        let start = ProcessLaunch.startDate()
        #expect(start != nil)
        #expect((start ?? .distantFuture) <= Date())
    }
}

@MainActor @Suite struct IntelligenceTests {
    private func make(_ state: PerformanceState = makeState()) -> (PerformanceCoordinator, IntelligentTaskScheduler, IntelligenceResourceManager, MemorySignatureStore) {
        let coordinator = PerformanceCoordinator(initialState: state)
        let scheduler = IntelligentTaskScheduler { [coordinator] in coordinator.currentPolicy.concurrency }
        let store = MemorySignatureStore()
        return (coordinator, scheduler, IntelligenceResourceManager(coordinator: coordinator, scheduler: scheduler, store: store), store)
    }

    @Test func unchangedInputsAreNotRecomputedEvenAcrossLaunches() async {
        let (coordinator, scheduler, manager, store) = make()
        let runs = Counter()
        let first = await manager.perform(.rediscover, key: "refresh", kind: .eventDriven, signature: "v1") {
            _ = await runs.enter()
            return true
        }
        let second = await manager.perform(.rediscover, key: "refresh", kind: .eventDriven, signature: "v1") {
            _ = await runs.enter()
            return true
        }
        #expect(first == .completed)
        #expect(second == .skippedUnchanged)

        let relaunched = IntelligenceResourceManager(coordinator: coordinator, scheduler: scheduler, store: store)
        let third = await relaunched.perform(.rediscover, key: "refresh", kind: .eventDriven, signature: "v1") {
            _ = await runs.enter()
            return true
        }
        let fourth = await relaunched.perform(.rediscover, key: "refresh", kind: .eventDriven, signature: "v2") {
            _ = await runs.enter()
            return true
        }
        #expect(third == .skippedUnchanged)
        #expect(fourth == .completed)
        #expect(await runs.enter() == 3)
        #expect(manager.statistics[.rediscover]?.skippedUnchanged == 1)
    }

    @Test func failedWorkIsRetriedNextTime() async {
        let (_, _, manager, _) = make()
        _ = await manager.perform(.moodStations, key: "pools", kind: .eventDriven, signature: "v1") { false }
        #expect(!manager.isUnchanged(key: "moodStations.pools", signature: "v1"))
        let retry = await manager.perform(.moodStations, key: "pools", kind: .eventDriven, signature: "v1") { true }
        #expect(retry == .completed)
        manager.invalidate(key: "moodStations.pools")
        #expect(!manager.isUnchanged(key: "moodStations.pools", signature: "v1"))
    }

    @Test func duplicateRequestsWhileRunningAreCoalesced() async {
        let (coordinator, _, manager, _) = make()
        let gate = Gate()
        let started = Gate()
        let running = Task { @MainActor in
            await manager.perform(.recommendations, key: "home", kind: .eventDriven) {
                await started.open()
                await gate.wait()
                return true
            }
        }
        await started.wait()
        #expect(coordinator.state.context.activeIntelligenceWorkloads == 1)
        let duplicate = await manager.perform(.recommendations, key: "home", kind: .eventDriven) { true }
        #expect(duplicate == .coalesced)
        await gate.open()
        #expect(await running.value == .completed)
        #expect(coordinator.state.context.activeIntelligenceWorkloads == 0)
    }

    @Test func thermalPressureDefersOptionalInferenceButNotUserRequests() async {
        let (coordinator, scheduler, manager, _) = make(makeState { $0.thermal = .serious })
        #expect(!manager.isAdmitted(.bulk))
        #expect(!manager.isAdmitted(.eventDriven))
        #expect(manager.isAdmitted(.interactive))
        let skipped = await manager.perform(.lyricTranslation, key: "library", kind: .bulk, waitsForAdmission: false) { true }
        #expect(skipped == .deferred)
        let interactive = await manager.perform(.lyricTranslation, key: "current", kind: .interactive) { true }
        #expect(interactive == .completed)

        let ran = Recorder<String>()
        let waiting = Task { @MainActor in
            await manager.perform(.libraryIntelligence, key: "index", kind: .eventDriven) {
                await ran.append("index")
                return true
            }
        }
        #expect(await eventually { await scheduler.diagnostics().totalQueued == 1 })
        #expect(await ran.values.isEmpty)
        coordinator.update { $0.thermal = .nominal }
        await scheduler.policyDidChange()
        #expect(await waiting.value == .completed)
    }

    @Test func persistedSignaturesStayBounded() async {
        let (_, _, manager, store) = make()
        for index in 0..<200 {
            _ = await manager.perform(.musicMemory, key: "k\(index)", kind: .eventDriven, signature: "s") { true }
        }
        #expect(store.loadSignatures().count <= IntelligenceResourceManager.signatureLimit)
        #expect(store.loadSignatures()["musicMemory.k199"] == "s")
    }
}

@MainActor @Suite struct AudioTests {
    @Test func playbackStartupIsMeasuredAndHoldsBackBackgroundWork() {
        let clock = ManualClock()
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let monitor = PerformanceMonitor(clock: clock)
        let audio = AudioEngineOptimizationSystem(coordinator: coordinator, monitor: monitor)

        audio.playbackStartRequested()
        #expect(coordinator.state.isPlaybackStarting)
        #expect(!coordinator.policy.admits(.low))
        clock.advance(0.085)
        audio.playbackStateChanged(isPlaying: true)
        #expect(!coordinator.state.isPlaybackStarting)
        #expect(coordinator.state.isPlaying)
        #expect(coordinator.policy.lifecycle == .foregroundPlayback)
        let summary = monitor.summary(for: .playbackStartup)
        #expect(summary.count == 1)
        #expect(abs(summary.last - 85) < 0.001)
        #expect(summary.provenance == .measured)

        audio.playbackStateChanged(isPlaying: false)
        #expect(!coordinator.state.isPlaying)
        #expect(monitor.summary(for: .playbackStartup).count == 1)
    }

    @Test func interruptedOrSupersededStartsAreNotRecordedAsLatency() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let monitor = PerformanceMonitor(clock: ManualClock())
        let audio = AudioEngineOptimizationSystem(coordinator: coordinator, monitor: monitor)
        var events: [String] = []
        audio.onEvent = { events.append($0) }

        audio.playbackStartRequested()
        audio.playbackStartRequested()
        audio.noteInterruption(began: true)
        audio.playbackStateChanged(isPlaying: true)
        audio.noteInterruption(began: false)
        audio.noteMediaServicesReset()
        audio.noteEngineRecovery(succeeded: true)
        audio.noteEngineRecovery(succeeded: false)

        #expect(monitor.summary(for: .playbackStartup).count == 0)
        #expect(audio.counters.abandonedStarts == 2)
        #expect(audio.counters.interruptionsBegan == 1)
        #expect(audio.counters.interruptionsEnded == 1)
        #expect(audio.counters.mediaServicesResets == 1)
        #expect(audio.counters.engineRecoveries == 1)
        #expect(audio.counters.engineRecoveryFailures == 1)
        #expect(events.count == 5)
    }

    @Test func abandonedStartReleasesTheHold() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let audio = AudioEngineOptimizationSystem(coordinator: coordinator, monitor: PerformanceMonitor(clock: ManualClock()))
        audio.playbackStartRequested()
        audio.playbackStartAbandoned()
        #expect(!coordinator.state.isPlaybackStarting)
        #expect(coordinator.policy.admits(.low))
    }

    @Test func competingPlaybackEnginesAreDetected() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let resources = AudioResourceManager(coordinator: coordinator)
        var competing: [[String]] = []
        resources.onCompetingPlaybackEngines = { competing.append($0) }
        resources.engineDidStart("engine", role: .musicPlayback)
        resources.engineDidStart("engine", role: .musicPlayback)
        resources.engineDidStart("preview", role: .transitionPreview)
        #expect(competing.isEmpty)
        resources.engineDidStart("second", role: .musicPlayback)
        #expect(competing == [["engine", "second"]])
        resources.engineDidStop("second")
        resources.engineDidStop("preview")
        #expect(resources.activeEngines == ["engine": .musicPlayback])
        #expect(resources.peakConcurrentEngines == 3)
    }

    @Test func optionalAudioWorkYieldsToThermalPressureButUserRequestsContinue() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let resources = AudioResourceManager(coordinator: coordinator)
        #expect(resources.allows(.trackAnalysis))
        #expect(resources.allows(.vocalSeparation))
        resources.processingDidBegin(.vocalSeparation)
        #expect(coordinator.state.context.activeAudioProcessing == ["vocalSeparation"])

        coordinator.update { $0.thermal = .serious }
        #expect(!resources.allows(.trackAnalysis))
        #expect(!resources.allows(.vocalSeparation))
        #expect(!resources.allows(.experienceProcessing))
        #expect(resources.allows(.transitionRendering))
        #expect(resources.allows(.vocalSeparation, userInitiated: true))

        coordinator.update { $0.thermal = .critical }
        #expect(!resources.allows(.transitionRendering))
        #expect(!resources.allows(.vocalSeparation, userInitiated: true))
        resources.processingDidEnd(.vocalSeparation)
        #expect(coordinator.state.context.activeAudioProcessing.isEmpty)
    }
}

@Suite struct DiagnosticsTests {
    @Test func eventLogIsBoundedInMemoryAndOnDisk() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var configuration = PerformanceConfiguration.standard
        configuration.diagnosticsEventLimit = 50
        configuration.diagnosticsDiskBudgetBytes = 2_000
        let manager = PerformanceDiagnosticsManager(configuration: configuration, directory: directory)
        for index in 0..<500 { manager.log(.thermal, "transition \(index)") }
        #expect(manager.events().count == 50)
        #expect(manager.events().last?.message == "transition 499")
        #expect(manager.counters()[.thermal] == 500)
        #expect(manager.persistIfNeeded())
        #expect(!manager.persistIfNeeded())
        let size = try Data(contentsOf: directory.appendingPathComponent("events.json")).count
        #expect(size <= 2_000)

        let reloaded = PerformanceDiagnosticsManager(configuration: configuration, directory: directory)
        #expect(!reloaded.events().isEmpty)
        #expect(reloaded.events().last?.message == "transition 499")
        reloaded.clear()
        #expect(reloaded.events().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("events.json").path))
    }

    @Test func corruptDiagnosticsFileIsIgnored() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("{ not json".utf8).write(to: directory.appendingPathComponent("events.json"))
        let manager = PerformanceDiagnosticsManager(directory: directory)
        #expect(manager.events().isEmpty)
        manager.log(.startup, "ok")
        #expect(manager.persistIfNeeded())
    }

    @Test func metricsKeepProvenanceAndIgnoreInvalidValues() {
        let clock = ManualClock()
        let monitor = PerformanceMonitor(clock: clock)
        let recorded = OSAllocatedUnfairLock(initialState: [PerformanceMetric]())
        monitor.onRecord = { metric, _ in recorded.withLock { $0.append(metric) } }
        #expect(monitor.summary(for: .tabSwitch).provenance == .unavailable)
        let interval = monitor.begin(.tabSwitch)
        clock.advance(0.04)
        #expect(abs(monitor.end(interval) - 40) < 0.001)
        monitor.record(.coldLaunch, value: 500, provenance: .estimated)
        monitor.record(.coldLaunch, value: .nan)
        monitor.record(.coldLaunch, value: -3)
        #expect(monitor.summary(for: .coldLaunch).count == 1)
        #expect(monitor.summary(for: .coldLaunch).provenance == .estimated)
        #expect(monitor.summary(for: .tabSwitch).mean == monitor.summary(for: .tabSwitch).last)
        #expect(recorded.withLock { $0 } == [.tabSwitch])
        #expect(monitor.allSummaries().count == 2)
    }

    @Test func budgetsClassifyMeasurements() {
        let detector = PerformanceRegressionDetector()
        #expect(detector.evaluate(.coldLaunch, value: 350).status == .withinTarget)
        #expect(detector.evaluate(.coldLaunch, value: 700).status == .withinBudget)
        #expect(detector.evaluate(.coldLaunch, value: 1_200).status == .overBudget)
        #expect(detector.evaluate(.coldLaunch, value: 1_200).needsAttention)
        #expect(detector.evaluate(.persistenceWrite, value: 9_000).status == .untracked)
        #expect(detector.evaluate(.idleCPU, value: 1.5).status == .withinBudget)
        #expect(detector.evaluate(.idleCPU, value: 9).status == .overBudget)
        #expect(PerformanceTargets.all.count == 13)
        #expect(PerformanceTargets.all.allSatisfy { $0.target <= $0.upperBudget })
    }

    @Test func regressionsAreDetectedAgainstAPersistedBaseline() {
        let saved = OSAllocatedUnfairLock<Data?>(initialState: nil)
        let detector = PerformanceRegressionDetector(load: { nil }, save: { data in saved.withLock { $0 = data } })
        #expect(detector.baseline(for: .playbackStartup) == nil)
        for value in [80.0, 82, 78, 81, 79] {
            #expect(!detector.evaluate(.playbackStartup, value: value).regressedFromBaseline)
        }
        #expect(detector.baseline(for: .playbackStartup) == 80)
        #expect(!detector.evaluate(.playbackStartup, value: 88).regressedFromBaseline)
        let verdict = detector.evaluate(.playbackStartup, value: 140)
        #expect(verdict.regressedFromBaseline)
        #expect(verdict.status == .withinBudget)
        #expect(verdict.needsAttention)

        let restored = PerformanceRegressionDetector(load: { saved.withLock { $0 } }, save: { _ in })
        #expect(restored.baseline(for: .playbackStartup) != nil)
        for _ in 0..<100 { restored.evaluate(.playbackStartup, value: 80) }
        #expect(restored.baseline(for: .playbackStartup) == 80)
    }

    @Test func corruptBaselinesAndSampledMetricsAreHandled() {
        let writes = Counter2()
        let detector = PerformanceRegressionDetector(load: { Data("garbage".utf8) }, save: { _ in writes.increment() })
        #expect(detector.baseline(for: .coldLaunch) == nil)
        for _ in 0..<50 { detector.evaluate(.foregroundCPU, value: 4) }
        #expect(writes.value == 0)
        #expect(detector.evaluate(.coldLaunch, value: .infinity).status == .untracked)
        #expect(writes.value == 0)
        detector.evaluate(.coldLaunch, value: 300)
        #expect(writes.value == 1)
    }

    @Test func ringBufferKeepsTheNewestElementsInOrder() {
        var buffer = BoundedRingBuffer<Int>(capacity: 4)
        #expect(buffer.last == nil)
        for value in 1...10 { buffer.append(value) }
        #expect(buffer.elements == [7, 8, 9, 10])
        #expect(buffer.last == 10)
        #expect(buffer.count == 4)
        buffer.removeAll()
        #expect(buffer.isEmpty)
        buffer.append(1)
        #expect(buffer.elements == [1])
    }
}

final class Counter2: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: 0)
    var value: Int { storage.withLock { $0 } }
    func increment() { storage.withLock { $0 += 1 } }
}

@MainActor @Suite struct FacadeTests {
    private func makeSystem() -> (AppPerformanceSystem, URL) {
        let suite = "AppPerformanceTests-\(UUID().uuidString)"
        let directory = temporaryDirectory(suite)
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        return (AppPerformanceSystem(defaults: defaults, diagnosticsDirectory: directory), directory)
    }

    @Test func systemWiresSignalsIntoPolicyDiagnosticsAndScheduler() async {
        let (system, directory) = makeSystem()
        defer { try? FileManager.default.removeItem(at: directory) }
        system.start()
        system.start()
        system.firstFrameDidRender()
        #expect(system.coordinator.state.phase == .active)
        #expect(system.cpu.isSampling)
        #expect(system.startup.didReachFirstFrame)

        system.memoryPressure.handle(.critical)
        #expect(system.coordinator.policy.profile == .essentialOperations)
        system.memoryPressure.handle(.normal)
        system.network.update(NetworkConditions(isOnline: false))
        system.audio.playbackStartRequested()
        system.audio.playbackStateChanged(isPlaying: true)
        system.lifecycle.applicationDidEnterBackground()
        #expect(!system.cpu.isSampling)
        #expect(system.coordinator.policy.lifecycle == .backgroundPlayback)
        system.lifecycle.applicationWillEnterForeground()
        system.lifecycle.applicationDidBecomeActive()
        #expect(system.cpu.isSampling)

        let snapshot = await system.snapshot()
        #expect(snapshot.policyTransitions > 0)
        #expect(snapshot.memoryWarnings == 1)
        #expect(snapshot.audio.playbackStarts == 1)
        #expect(snapshot.metrics[.playbackStartup]?.count == 1)
        #expect(snapshot.metrics[.warmLaunch]?.count == 1)
        #expect(snapshot.metrics[.coldLaunch] != nil)
        #expect((snapshot.footprintBytes ?? 0) > 0)
        #expect(snapshot.cacheBudgets.artworkDiskBytes > 0)
        let categories = Set(snapshot.events.map(\.category))
        #expect(categories.isSuperset(of: [.policy, .memory, .network]))
        #expect(system.diagnostics.persistIfNeeded())
    }

    @Test func crashLoopingLaunchStartsInSafeMode() {
        let suite = "AppPerformanceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.set(5, forKey: LaunchHealthMonitor.unstableLaunchesKey)
        let directory = temporaryDirectory(suite)
        defer { try? FileManager.default.removeItem(at: directory) }
        let system = AppPerformanceSystem(defaults: defaults, diagnosticsDirectory: directory)
        #expect(system.stability.isCrashLooping)
        #expect(system.startup.isSafeMode)
        system.stability.markLaunchStable()
        #expect(defaults.integer(forKey: LaunchHealthMonitor.unstableLaunchesKey) == 0)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func enteringTheBackgroundWithoutPlaybackMarksTheLaunchStable() {
        let suite = "AppPerformanceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let directory = temporaryDirectory(suite)
        defer { try? FileManager.default.removeItem(at: directory) }
        let system = AppPerformanceSystem(defaults: defaults, diagnosticsDirectory: directory)
        system.start()
        system.firstFrameDidRender()
        #expect(defaults.integer(forKey: LaunchHealthMonitor.unstableLaunchesKey) == 1)
        system.lifecycle.applicationDidEnterBackground()
        #expect(defaults.integer(forKey: LaunchHealthMonitor.unstableLaunchesKey) == 0)
        defaults.removePersistentDomain(forName: suite)
    }
}
