import Foundation
import os
import Testing
@testable import AppPerformance

@MainActor
final class FakeBackgroundHost: BackgroundTaskHost {
    var nextIdentifier = 1
    var began: [Int: String] = [:]
    var ended: [Int] = []
    var expirations: [Int: @MainActor @Sendable () -> Void] = [:]
    var refuses = false

    func beginTask(named name: String, expiration: @escaping @MainActor @Sendable () -> Void) -> Int? {
        guard !refuses else { return nil }
        let identifier = nextIdentifier
        nextIdentifier += 1
        began[identifier] = name
        expirations[identifier] = expiration
        return identifier
    }

    func endTask(_ identifier: Int) {
        ended.append(identifier)
    }
}

@MainActor @Suite struct MemoryTests {
    @Test func warningReleasesOnlyTheLeastImportantTiersInOrder() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let resources = MemoryResourceManager(capabilities: coordinator.state.capabilities)
        let manager = MemoryPressureManager(coordinator: coordinator, resources: resources, clock: ManualClock())
        var released: [String] = []
        resources.register("models", tier: .inactiveModels) { released.append("models") }
        resources.register("derived", tier: .derivedData) { released.append("derived") }
        resources.register("images", tier: .decodedMedia) { released.append("images") }
        resources.register("prefetch", tier: .speculativeWork) { released.append("prefetch") }

        manager.handle(.warning)
        #expect(coordinator.state.memoryPressure == .warning)
        #expect(await eventually { await MainActor.run { resources.reclaimCount == 1 } })
        #expect(released == ["prefetch", "images"])
        #expect(resources.lastReclaimedTier == .decodedMedia)
    }

    @Test func criticalReleasesEverythingInImportanceOrder() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let resources = MemoryResourceManager(capabilities: coordinator.state.capabilities)
        let manager = MemoryPressureManager(coordinator: coordinator, resources: resources, clock: ManualClock())
        var released: [String] = []
        resources.register("last", tier: .lastResort) { released.append("last") }
        resources.register("models", tier: .inactiveModels) { released.append("models") }
        resources.register("images", tier: .decodedMedia) { released.append("images") }
        resources.register("derived", tier: .derivedData) { released.append("derived") }
        resources.register("prefetch", tier: .speculativeWork) { released.append("prefetch") }

        manager.handle(.critical)
        #expect(coordinator.policy.profile == .essentialOperations)
        #expect(await eventually { await MainActor.run { resources.reclaimCount == 1 } })
        #expect(released == ["prefetch", "images", "derived", "models", "last"])
        #expect(manager.criticalCount == 1)
    }

    @Test func escalationDuringAReclaimRunsTheDeeperTiersAfterwards() async {
        let resources = MemoryResourceManager(capabilities: .unknown)
        let gate = Gate()
        var released: [String] = []
        resources.register("images", tier: .decodedMedia) {
            released.append("images")
            await gate.wait()
        }
        resources.register("models", tier: .inactiveModels) { released.append("models") }
        let task = resources.reclaim(through: .decodedMedia)
        _ = await eventually { await MainActor.run { released == ["images"] } }
        resources.reclaim(through: .lastResort)
        await gate.open()
        await task.value
        #expect(released == ["images", "images", "models"])
        #expect(resources.reclaimCount == 2)
        released.removeAll()
        await resources.reclaim(through: .lastResort, from: .inactiveModels).value
        #expect(released == ["models"])
    }

    @Test func pressureRecoversAndNormalEventClearsImmediately() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let resources = MemoryResourceManager(capabilities: coordinator.state.capabilities)
        let manager = MemoryPressureManager(coordinator: coordinator, resources: resources, clock: ManualClock())
        manager.handle(.critical)
        manager.handle(.warning)
        #expect(manager.level == .critical)
        manager.handle(.normal)
        #expect(manager.level == .normal)
        #expect(coordinator.state.memoryPressure == .normal)
        #expect(coordinator.policy.allowsAutomaticPrefetch)
    }

    @Test func pressureClearsItselfAfterTheCooldown() async {
        var configuration = PerformanceConfiguration.standard
        configuration.memoryRecoveryCooldown = 0.05
        let coordinator = PerformanceCoordinator(configuration: configuration, initialState: makeState())
        let resources = MemoryResourceManager(capabilities: coordinator.state.capabilities)
        let manager = MemoryPressureManager(coordinator: coordinator, resources: resources, clock: ManualClock())
        manager.handle(.warning)
        #expect(coordinator.state.memoryPressure == .warning)
        #expect(await eventually { await MainActor.run { coordinator.state.memoryPressure == .normal } })
    }

    @Test func footprintOverBudgetDegradesGracefullyAndIsRateLimited() async {
        let clock = ManualClock()
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let resources = MemoryResourceManager(capabilities: coordinator.state.capabilities)
        let manager = MemoryPressureManager(coordinator: coordinator, resources: resources, clock: clock)
        var released: [String] = []
        resources.register("cancel-work", tier: .speculativeWork) { released.append("cancel-work") }
        resources.register("images", tier: .decodedMedia) { released.append("images") }
        resources.register("derived", tier: .derivedData) { released.append("derived") }
        resources.register("models", tier: .inactiveModels) { released.append("models") }
        let soft = resources.budget.softLimitBytes

        #expect(!manager.evaluateFootprint(soft - 1))
        #expect(manager.evaluateFootprint(soft + 1))
        #expect(!manager.evaluateFootprint(soft + 1))
        #expect(await eventually { await MainActor.run { resources.reclaimCount == 1 } })
        #expect(released == ["images"])

        clock.advance(61)
        #expect(!manager.evaluateFootprint(soft + 1))
        clock.advance(60)
        #expect(manager.evaluateFootprint(resources.budget.hardLimitBytes + 1))
        #expect(await eventually { await MainActor.run { resources.reclaimCount == 2 } })
        #expect(released == ["images", "images", "derived"])
        #expect(coordinator.state.memoryPressure == .normal)

        clock.advance(200)
        #expect(!manager.evaluateFootprint(soft + 1))
        #expect(!manager.evaluateFootprint(soft - 1))
        #expect(manager.evaluateFootprint(soft + 1))
    }

    @Test func footprintReadingIsAvailableOnThisPlatform() {
        let bytes = MemoryFootprint.currentBytes()
        #expect((bytes ?? 0) > 1_000_000)
    }
}

@MainActor @Suite struct LifecycleTests {
    @Test func phasesMapToResourcePolicies() {
        let clock = ManualClock()
        var initial = makeState()
        initial.phase = .launching
        let coordinator = PerformanceCoordinator(initialState: initial)
        let lifecycle = ApplicationLifecycleManager(coordinator: coordinator, clock: clock)
        #expect(coordinator.policy.lifecycle == .launching)
        #expect(!coordinator.policy.admits(.discretionary))

        lifecycle.markLaunchCompleted()
        #expect(coordinator.policy.lifecycle == .foregroundInteractive)

        clock.advance(31)
        lifecycle.evaluateIdle()
        #expect(coordinator.policy.lifecycle == .foregroundIdle)

        lifecycle.noteUserInteraction()
        #expect(coordinator.policy.lifecycle == .foregroundInteractive)
        #expect(coordinator.state.context.isUserInteracting)
        #expect(!coordinator.policy.admits(.discretionary))
        clock.advance(0.5)
        lifecycle.evaluateInteractionRelease()
        #expect(!coordinator.state.context.isUserInteracting)
        #expect(coordinator.policy.admits(.discretionary))

        coordinator.update { $0.isPlaying = true }
        #expect(coordinator.policy.lifecycle == .foregroundPlayback)

        var backgroundWasPlaying: Bool?
        lifecycle.onDidEnterBackground = { backgroundWasPlaying = $0 }
        lifecycle.applicationWillResignActive()
        #expect(coordinator.state.phase == .inactive)
        lifecycle.applicationDidEnterBackground()
        #expect(backgroundWasPlaying == true)
        #expect(coordinator.policy.lifecycle == .backgroundPlayback)

        coordinator.update { $0.isPlaying = false }
        #expect(coordinator.policy.lifecycle == .backgroundIdle)
        #expect(!coordinator.policy.admits(.discretionary))

        var away: TimeInterval?
        var resume: Double?
        lifecycle.onWillEnterForeground = { away = $0 }
        lifecycle.onResumeMeasured = { resume = $0 }
        clock.advance(120)
        lifecycle.applicationWillEnterForeground()
        clock.advance(0.08)
        lifecycle.applicationDidBecomeActive()
        #expect(away == 120)
        #expect(abs((resume ?? 0) - 80) < 0.001)
        #expect(coordinator.policy.lifecycle == .foregroundInteractive)
        #expect(lifecycle.backgroundTransitions == 1)
        #expect(lifecycle.foregroundTransitions == 1)
    }

    @Test func screenLockAndVisibleSurfacesAreTracked() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let lifecycle = ApplicationLifecycleManager(coordinator: coordinator, clock: ManualClock())
        lifecycle.setScreenLocked(true)
        #expect(coordinator.state.isScreenLocked)
        lifecycle.setSurface("nowPlaying", visible: true)
        lifecycle.setSurface("nowPlaying", visible: true)
        #expect(coordinator.state.context.visibleSurfaces == ["nowPlaying"])
        lifecycle.applicationDidEnterBackground()
        #expect(coordinator.state.context.visibleSurfaces.isEmpty)
    }

    @Test func interactionsWhileBackgroundedAreIgnored() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let lifecycle = ApplicationLifecycleManager(coordinator: coordinator, clock: ManualClock())
        lifecycle.applicationDidEnterBackground()
        lifecycle.noteUserInteraction()
        #expect(!coordinator.state.context.isUserInteracting)
    }
}

@MainActor @Suite struct BackgroundExecutionTests {
    @Test func completedWorkEndsItsAssertionExactlyOnce() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let host = FakeBackgroundHost()
        let manager = BackgroundExecutionManager(coordinator: coordinator, host: host)
        var ran = false
        await manager.perform("flush") { ran = true }.value
        #expect(ran)
        #expect(host.began == [1: "flush"])
        #expect(host.ended == [1])
        #expect(manager.completedCount == 1)
        #expect(manager.expiredCount == 0)
        #expect(coordinator.state.context.pendingBackgroundOperations == 0)
    }

    @Test func expirationCancelsTheWorkAndEndsTheAssertionOnce() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let host = FakeBackgroundHost()
        let manager = BackgroundExecutionManager(coordinator: coordinator, host: host)
        var expired: [String] = []
        var sawCancellation = false
        manager.onExpiration = { expired.append($0) }
        let started = Gate()
        let work = manager.perform("sync") {
            await started.open()
            while !Task.isCancelled { await Task.yield() }
            sawCancellation = true
        }
        await started.wait()
        #expect(coordinator.state.context.pendingBackgroundOperations == 1)
        host.expirations[1]?()
        host.expirations[1]?()
        await work.value
        #expect(sawCancellation)
        #expect(expired == ["sync"])
        #expect(host.ended == [1])
        #expect(manager.expiredCount == 1)
        #expect(manager.completedCount == 0)
        #expect(manager.activeNames.isEmpty)
    }

    @Test func watchdogStopsWorkThatOverrunsItsBudget() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let host = FakeBackgroundHost()
        let manager = BackgroundExecutionManager(coordinator: coordinator, host: host)
        let work = manager.perform("slow", timeout: 0.05) {
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        }
        await work.value
        #expect(manager.expiredCount == 1)
        #expect(host.ended == [1])
    }

    @Test func workStillRunsWhenTheSystemRefusesAnAssertion() async {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let host = FakeBackgroundHost()
        host.refuses = true
        let manager = BackgroundExecutionManager(coordinator: coordinator, host: host)
        var ran = false
        await manager.perform("flush") { ran = true }.value
        #expect(ran)
        #expect(host.ended.isEmpty)
    }
}

@MainActor @Suite struct RenderingTests {
    @Test func renderingPolicyTracksThermalPowerAndVisibility() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let rendering = RenderingOptimizationSystem(coordinator: coordinator)
        rendering.start()
        #expect(rendering.policy.allowsAnimatedArtwork)
        #expect(rendering.policy.animatesDecorations)

        coordinator.update { $0.isLowPowerMode = true }
        #expect(!rendering.policy.allowsAnimatedArtwork)
        #expect(rendering.policy.decorativeFrameRateCap == nil)

        coordinator.update {
            $0.isLowPowerMode = false
            $0.thermal = .serious
        }
        #expect(!rendering.policy.allowsDecorativeAnimation)
        #expect(rendering.policy.decorativeFrameRateCap == 30)

        coordinator.update {
            $0.thermal = .nominal
            $0.phase = .background
        }
        #expect(!rendering.policy.isSceneVisible)
        #expect(!rendering.policy.animatesDecorations)
    }

    @Test func frameRatesRespectDeviceAndPolicyCaps() {
        let proMotion = AdaptiveFrameRateManager(maximumFramesPerSecond: 120)
        #expect(proMotion.framesPerSecond(for: .interactive, cap: 30) == 120)
        #expect(proMotion.framesPerSecond(for: .decorative, cap: nil) == 120)
        #expect(proMotion.framesPerSecond(for: .decorative, cap: 30) == 30)
        #expect(proMotion.framesPerSecond(for: .ambient, cap: nil) == 30)
        let standard = AdaptiveFrameRateManager(maximumFramesPerSecond: 60)
        #expect(standard.framesPerSecond(for: .interactive, cap: nil) == 60)
        #expect(standard.frameRateRange(for: .decorative, cap: 30).preferred == 30)
        #expect(standard.minimumFrameInterval(for: .ambient, cap: nil) == 1.0 / 30)
    }

    @Test func renderingResourcesAreReleasedOnPressureAndWhenHidden() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let gpu = GPUResourceManager(coordinator: coordinator)
        gpu.start()
        var released: [String] = []
        gpu.register("backdrop", kind: .blurredBackdrop) { released.append("backdrop") }
        gpu.register("motion", kind: .animatedArtwork, releasesWhenHidden: true) { released.append("motion") }

        coordinator.update { $0.thermal = .critical }
        #expect(Set(released) == ["backdrop", "motion"])
        coordinator.update { $0.thermal = .serious }
        #expect(released.count == 2)

        released.removeAll()
        coordinator.update {
            $0.thermal = .nominal
            $0.isPlaying = true
        }
        coordinator.update { $0.phase = .background }
        #expect(released == ["motion"])

        released.removeAll()
        coordinator.update { $0.phase = .active }
        coordinator.update { $0.isPlaying = false }
        coordinator.update { $0.phase = .background }
        #expect(Set(released) == ["backdrop", "motion"])
        #expect(gpu.releaseCount == 3)
    }
}

@MainActor @Suite struct EnergyAndCPUTests {
    @Test func energyChangesFlowIntoPolicy() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let source = EnergySource()
        let energy = EnergyEfficiencyManager(coordinator: coordinator) { source.state }
        var changes = 0
        energy.onChange = { _, _ in changes += 1 }
        energy.refresh()
        energy.refresh()
        #expect(changes == 1)
        #expect(coordinator.policy.profile == .balanced)

        source.state.isLowPowerMode = true
        energy.refresh()
        #expect(coordinator.policy.profile == .energyEfficient)
        #expect(!energy.state.allowsOpportunisticMaintenance)
        #expect(energy.state.prefersDeferredTransfers)

        source.state.battery = BatteryStatus(charge: .charging, level: 0.3)
        energy.refresh()
        #expect(energy.state.allowsOpportunisticMaintenance)
    }

    @Test func cpuUsageIsDerivedFromDeltas() {
        var sampler = CPUUsageSampler()
        #expect(sampler.sample(cpuTime: 10, wallTime: 100) == nil)
        #expect(sampler.sample(cpuTime: 10.5, wallTime: 110) == 5)
        #expect(sampler.sample(cpuTime: 10.5, wallTime: 110) == nil)
        #expect(sampler.sample(cpuTime: 30.5, wallTime: 120) == 200)
    }

    @Test func samplingBacksOffWhenIdleAndTightensUnderLoad() {
        var cadence = CPUSamplingCadence()
        #expect(cadence.interval == 20)
        for _ in 0..<3 { cadence.ingest(percent: 0.5) }
        #expect(cadence.interval == 40)
        for _ in 0..<5 { cadence.ingest(percent: 0.5) }
        #expect(cadence.interval == 120)
        cadence.ingest(percent: 95)
        #expect(cadence.interval == 5)
        #expect(!cadence.isContended)
        cadence.ingest(percent: 95)
        #expect(cadence.isContended)
        cadence.ingest(percent: 60)
        #expect(cadence.isContended)
        cadence.ingest(percent: 20)
        cadence.ingest(percent: 20)
        #expect(!cadence.isContended)
        #expect(cadence.interval == 20)
    }

    @Test func sustainedLoadLowersOptionalConcurrency() {
        let clock = ManualClock()
        let coordinator = PerformanceCoordinator(initialState: makeState())
        let cpuTime = CPUTimeSource()
        let cpu = CPUResourceManager(coordinator: coordinator, clock: clock) { cpuTime.value }
        var samples: [Double] = []
        cpu.onSample = { percent, _ in samples.append(percent) }
        #expect(cpu.takeSample() == nil)
        for _ in 0..<2 {
            clock.advance(10)
            cpuTime.add(9.5)
            cpu.takeSample()
        }
        #expect(samples == [95, 95])
        #expect(coordinator.state.context.isCPUContended)
        #expect(!coordinator.policy.admits(.discretionary))
        #expect(coordinator.policy.concurrency.limit(for: .low) == 1)
        for _ in 0..<2 {
            clock.advance(10)
            cpuTime.add(0.5)
            cpu.takeSample()
        }
        #expect(!coordinator.state.context.isCPUContended)
        #expect(coordinator.policy.admits(.discretionary))
    }

    @Test func processCPUTimeIsReadable() {
        #expect((ProcessCPUTime.current() ?? -1) >= 0)
    }
}

@MainActor
final class EnergySource {
    var state = EnergyState(isLowPowerMode: false, battery: BatteryStatus(charge: .unplugged, level: 0.8))
}

final class CPUTimeSource: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: TimeInterval(0))

    var value: TimeInterval { storage.withLock { $0 } }

    func add(_ seconds: TimeInterval) {
        storage.withLock { $0 += seconds }
    }
}
