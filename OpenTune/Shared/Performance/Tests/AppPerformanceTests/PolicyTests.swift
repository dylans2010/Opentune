import Foundation
import Testing
@testable import AppPerformance

@Suite struct PolicyTests {
    @Test func nominalForegroundIsBalancedAndPermitsEverything() {
        let policy = PerformancePolicy.resolve(makeState())
        #expect(policy.profile == .balanced)
        #expect(policy.allowsDiscretionaryIntelligence)
        #expect(policy.allowsBulkTranslation)
        #expect(policy.allowsLibraryIndexing)
        #expect(policy.allowsAutomaticPrefetch)
        #expect(policy.allowsAnimatedArtwork)
        #expect(policy.allowsDecorativeAnimation)
        #expect(policy.decorativeFrameRateCap == nil)
        #expect(policy.downloadConcurrencyCap == 3)
        #expect(policy.cacheBudgetScale == 1)
    }

    @Test func chargingHighEndDeviceUsesMaximumPerformance() {
        let policy = PerformancePolicy.resolve(makeState { $0.battery = BatteryStatus(charge: .charging, level: 0.5) })
        #expect(policy.profile == .maximumPerformance)
        #expect(policy.concurrency.limit(for: .discretionary) >= 1)
    }

    @Test func fairReducesDiscretionaryWorkButKeepsFeatures() {
        let nominal = PerformancePolicy.resolve(makeState())
        let fair = PerformancePolicy.resolve(makeState { $0.thermal = .fair })
        #expect(fair.profile == .energyEfficient)
        #expect(fair.concurrency.limit(for: .low) < nominal.concurrency.limit(for: .low))
        #expect(fair.expensiveOperationLimit == 1)
        #expect(fair.intelligenceConcurrency == 1)
        #expect(fair.downloadConcurrencyCap == 2)
        #expect(fair.decorativeFrameRateCap == nil)
        #expect(fair.allowsAnimatedArtwork)
        #expect(fair.allowsLibraryIndexing)
    }

    @Test func seriousSuspendsOptionalWorkAndStaticArtwork() {
        let policy = PerformancePolicy.resolve(makeState { $0.thermal = .serious })
        #expect(policy.profile == .thermalProtection)
        #expect(!policy.allowsDiscretionaryIntelligence)
        #expect(!policy.allowsLibraryIndexing)
        #expect(!policy.allowsBulkTranslation)
        #expect(!policy.allowsAnimatedArtwork)
        #expect(!policy.allowsDecorativeAnimation)
        #expect(!policy.allowsAutomaticPrefetch)
        #expect(policy.intelligenceConcurrency == 0)
        #expect(policy.downloadConcurrencyCap == 1)
        #expect(policy.cacheBudgetScale == 0.5)
        #expect(policy.shouldReleaseInactiveResources)
        #expect(policy.admits(.high))
        #expect(policy.admits(.normal))
        #expect(!policy.admits(.low))
    }

    @Test func criticalEntersEssentialOperations() {
        let policy = PerformancePolicy.resolve(makeState { $0.thermal = .critical })
        #expect(policy.profile == .essentialOperations)
        #expect(policy.downloadConcurrencyCap == 0)
        #expect(!policy.allowsAutomaticDownloads)
        #expect(!policy.allowsMaintenance)
        #expect(!policy.allowsVocalSeparation)
        #expect(policy.cacheBudgetScale == 0.25)
        #expect(policy.concurrency.limit(for: .critical) == Int.max)
        #expect(policy.admits(.high))
        #expect(policy.concurrency.limit(for: .normal) == 1)
    }

    @Test func everyThermalLevelKeepsCriticalAndHighWorkAdmitted() {
        for level in ThermalLevel.allCases {
            for memory in [MemoryPressureLevel.normal, .warning, .critical] {
                let policy = PerformancePolicy.resolve(makeState {
                    $0.thermal = level
                    $0.memoryPressure = memory
                    $0.isLowPowerMode = true
                    $0.phase = .background
                })
                #expect(policy.admits(.critical))
                #expect(policy.admits(.high))
            }
        }
    }

    @Test func lowPowerModeDefersOptionalWorkAndAnimation() {
        let policy = PerformancePolicy.resolve(makeState { $0.isLowPowerMode = true })
        #expect(policy.profile == .energyEfficient)
        #expect(!policy.allowsDiscretionaryIntelligence)
        #expect(!policy.allowsBulkTranslation)
        #expect(!policy.allowsAutomaticPrefetch)
        #expect(!policy.allowsAnimatedArtwork)
        #expect(!policy.allowsMaintenance)
        #expect(policy.decorativeFrameRateCap == nil)
        #expect(policy.allowsLibraryIndexing)
        #expect(policy.admits(.normal))
    }

    @Test func lowPowerModeOnExternalPowerStillAllowsMaintenance() {
        let policy = PerformancePolicy.resolve(makeState {
            $0.isLowPowerMode = true
            $0.battery = BatteryStatus(charge: .charging, level: 0.4)
            $0.isUserIdle = true
        })
        #expect(policy.allowsMaintenance)
    }

    @Test func lowBatteryBehavesLikeEnergySaving() {
        let policy = PerformancePolicy.resolve(makeState { $0.battery = BatteryStatus(charge: .unplugged, level: 0.15) })
        #expect(policy.profile == .energyEfficient)
        #expect(!policy.allowsAutomaticPrefetch)
        #expect(!policy.allowsMaintenance)
    }

    @Test func backgroundWithoutPlaybackStopsOptionalWork() {
        let policy = PerformancePolicy.resolve(makeState { $0.phase = .background })
        #expect(policy.lifecycle == .backgroundIdle)
        #expect(policy.concurrency.limit(for: .low) == 1)
        #expect(!policy.admits(.discretionary))
        #expect(!policy.allowsMaintenance)
        #expect(!policy.allowsAnimatedArtwork)
        #expect(policy.shouldReleaseInactiveResources)
    }

    @Test func backgroundPlaybackKeepsOnlyBoundedLowPriorityWork() {
        let policy = PerformancePolicy.resolve(makeState {
            $0.phase = .background
            $0.isPlaying = true
        })
        #expect(policy.lifecycle == .backgroundPlayback)
        #expect(policy.concurrency.limit(for: .low) == 1)
        #expect(!policy.admits(.discretionary))
        #expect(!policy.shouldReleaseInactiveResources)
    }

    @Test func playbackStartHoldsBackLowPriorityWork() {
        let policy = PerformancePolicy.resolve(makeState { $0.isPlaybackStarting = true })
        #expect(!policy.admits(.low))
        #expect(!policy.admits(.discretionary))
        #expect(policy.admits(.normal))
    }

    @Test func userInteractionHoldsBackDiscretionaryWorkOnly() {
        let policy = PerformancePolicy.resolve(makeState { $0.context.isUserInteracting = true })
        #expect(!policy.admits(.discretionary))
        #expect(policy.admits(.low))
    }

    @Test func memoryPressureScalesCachesAndStopsPrefetch() {
        let warning = PerformancePolicy.resolve(makeState { $0.memoryPressure = .warning })
        #expect(warning.cacheBudgetScale == 0.5)
        #expect(!warning.allowsAutomaticPrefetch)
        #expect(!warning.allowsAnimatedArtwork)
        let critical = PerformancePolicy.resolve(makeState { $0.memoryPressure = .critical })
        #expect(critical.profile == .essentialOperations)
        #expect(critical.intelligenceConcurrency == 0)
        #expect(critical.cacheBudgetScale == 0.25)
    }

    @Test func networkAndStorageGateSpeculativeTransfers() {
        #expect(!PerformancePolicy.resolve(makeState { $0.network.isOnline = false }).allowsAutomaticPrefetch)
        #expect(!PerformancePolicy.resolve(makeState { $0.network.isExpensive = true }).allowsAutomaticPrefetch)
        #expect(!PerformancePolicy.resolve(makeState { $0.network.isConstrained = true }).allowsAutomaticPrefetch)
        let lowStorage = PerformancePolicy.resolve(makeState { $0.storage = .low })
        #expect(!lowStorage.allowsAutomaticDownloads)
        #expect(!lowStorage.allowsAutomaticPrefetch)
        #expect(PerformancePolicy.resolve(makeState { $0.storage = .critical }).downloadConcurrencyCap == 0)
    }

    @Test func reduceMotionDisablesDecorativeAnimationOnly() {
        let policy = PerformancePolicy.resolve(makeState { $0.prefersReducedMotion = true })
        #expect(!policy.allowsDecorativeAnimation)
        #expect(policy.allowsAnimatedArtwork)
    }

    @Test func constrainedDevicesNeverUseMaximumPerformance() {
        let policy = PerformancePolicy.resolve(makeState {
            $0.capabilities = DeviceCapabilities(physicalMemoryBytes: 3 * 1_073_741_824, processorCount: 6, maximumFramesPerSecond: 60)
            $0.battery = BatteryStatus(charge: .charging, level: 1)
        })
        #expect(policy.profile == .energyEfficient)
    }

    @MainActor @Test func coordinatorNotifiesOnlyOnPolicyChanges() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        var notifications = 0
        let observation = coordinator.observe { _, _ in notifications += 1 }
        coordinator.update { $0.context.visibleSurfaces.insert("home") }
        #expect(notifications == 0)
        coordinator.update { $0.thermal = .serious }
        #expect(notifications == 1)
        coordinator.update { $0.thermal = .serious }
        #expect(notifications == 1)
        #expect(coordinator.currentPolicy.profile == .thermalProtection)
        #expect(coordinator.policyTransitionCount == 1)
        observation.cancel()
        coordinator.update { $0.thermal = .nominal }
        #expect(notifications == 1)
    }

    @MainActor @Test func coordinatorDeliversReentrantUpdatesInOrder() {
        let coordinator = PerformanceCoordinator(initialState: makeState())
        var seen: [ThermalLevel] = []
        coordinator.observe { policy, _ in
            seen.append(policy.thermal)
            if policy.thermal == .fair { coordinator.update { $0.thermal = .serious } }
        }
        coordinator.observe { policy, _ in seen.append(policy.thermal) }
        coordinator.update { $0.thermal = .fair }
        #expect(seen.last == .serious)
        #expect(coordinator.policy.thermal == .serious)
    }

    @Test func memoryBudgetAdaptsToPhysicalMemory() {
        let small = MemoryBudget.resolve(capabilities: DeviceCapabilities(physicalMemoryBytes: 3 * 1_073_741_824, processorCount: 6, maximumFramesPerSecond: 60))
        let large = MemoryBudget.resolve(capabilities: DeviceCapabilities(physicalMemoryBytes: 12 * 1_073_741_824, processorCount: 6, maximumFramesPerSecond: 120))
        #expect(small.softLimitBytes == 150 * 1_048_576)
        #expect(large.softLimitBytes == 250 * 1_048_576)
        #expect(small.hardLimitBytes > small.softLimitBytes)
    }

    @Test func cacheBudgetsFollowDeviceStorageAndPressure() {
        let high = DeviceCapabilities(physicalMemoryBytes: 8 * 1_073_741_824, processorCount: 6, maximumFramesPerSecond: 120)
        let constrained = DeviceCapabilities(physicalMemoryBytes: 3 * 1_073_741_824, processorCount: 6, maximumFramesPerSecond: 60)
        let roomy = CacheBudgetPlanner.budgets(capabilities: high, availableStorageBytes: 50_000_000_000, storage: .normal, scale: 1)
        #expect(roomy.artworkMemoryBytes == 48 * 1_048_576)
        #expect(roomy.artworkDiskBytes == 250 * 1_048_576)
        #expect(roomy.translationDiskBytes == 100 * 1_048_576)
        #expect(roomy.diagnosticsBytes == 10 * 1_048_576)
        let small = CacheBudgetPlanner.budgets(capabilities: constrained, availableStorageBytes: 50_000_000_000, storage: .normal, scale: 1)
        #expect(small.artworkMemoryBytes == 24 * 1_048_576)
        let pressured = CacheBudgetPlanner.budgets(capabilities: high, availableStorageBytes: 50_000_000_000, storage: .normal, scale: 0.25)
        #expect(pressured.artworkMemoryBytes == 12 * 1_048_576)
        let full = CacheBudgetPlanner.budgets(capabilities: high, availableStorageBytes: 100_000_000, storage: .critical, scale: 1)
        #expect(full.artworkDiskBytes == 50 * 1_048_576)
        #expect(full.artworkDiskBytes < roomy.artworkDiskBytes)
    }
}
