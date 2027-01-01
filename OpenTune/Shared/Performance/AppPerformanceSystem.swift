import Foundation

struct PerformanceSnapshot: Sendable {
    var state: PerformanceState
    var policy: PerformancePolicy
    var policyTransitions: Int
    var reportedThermal: ThermalLevel
    var footprintBytes: UInt64?
    var availableMemoryBytes: UInt64?
    var memoryBudget: MemoryBudget
    var memoryWarnings: Int
    var memoryReclaims: Int
    var cpuPercent: Double?
    var cpuSampleInterval: TimeInterval
    var availableStorageBytes: Int64?
    var cacheBudgets: CacheBudgets
    var scheduler: TaskSchedulerDiagnostics
    var metrics: [PerformanceMetric: MetricSummary]
    var audio: AudioEventCounters
    var activeEngines: [String: AudioEngineRole]
    var persistence: [String: PersistenceOperationStatistics]
    var circuitBreakers: [String: CircuitBreaker.State]
    var startupTasks: [StartupTaskRecord]
    var essentialStartupMilliseconds: Double?
    var firstFrameMilliseconds: Double?
    var processLaunchMilliseconds: Double?
    var isSafeStartup: Bool
    var backgroundTasksCompleted: Int
    var backgroundTasksExpired: Int
    var events: [PerformanceEvent]
}

@MainActor
final class AppPerformanceSystem {
    static let shared = AppPerformanceSystem()

    let configuration: PerformanceConfiguration
    let coordinator: PerformanceCoordinator
    let devices: DeviceCapabilityManager
    let thermal: ThermalManagementSystem
    let energy: EnergyEfficiencyManager
    let cpu: CPUResourceManager
    let memoryResources: MemoryResourceManager
    let memoryPressure: MemoryPressureManager
    let scheduler: IntelligentTaskScheduler
    let lifecycle: ApplicationLifecycleManager
    let background: BackgroundExecutionManager
    let startup: StartupOptimizationManager
    let intelligence: IntelligenceResourceManager
    let rendering: RenderingOptimizationSystem
    let gpu: GPUResourceManager
    let audioResources: AudioResourceManager
    let audio: AudioEngineOptimizationSystem
    let network: NetworkEfficiencyManager
    let storage: StorageOptimizationManager
    let database: DatabasePerformanceManager
    let stability: ApplicationStabilityManager
    let recovery: ResourceRecoveryManager
    let diagnostics: PerformanceDiagnosticsManager
    let monitor: PerformanceMonitor
    let regression: PerformanceRegressionDetector

    private var started = false
    private var observation: PerformanceObservation?
    private var stabilityTask: Task<Void, Never>?
    private var backgroundGuardTask: Task<Void, Never>?
    private var backgroundSampler = CPUUsageSampler()
    private var backgroundSafeguard = CPUSafeguard()
    private var lastLifecycle: LifecycleCondition = .launching
    private var lastRegressionLog: [PerformanceMetric: TimeInterval] = [:]
    private static let regressionLogInterval: TimeInterval = 600

    init(
        configuration: PerformanceConfiguration = .standard,
        defaults: UserDefaults = .standard,
        diagnosticsDirectory: URL? = PerformanceDiagnosticsManager.defaultDirectory()
    ) {
        self.configuration = configuration
        let devices = DeviceCapabilityManager()
        var initial = PerformanceState()
        initial.capabilities = devices.capabilities
        let coordinator = PerformanceCoordinator(configuration: configuration, initialState: initial)
        let monitor = PerformanceMonitor()
        let scheduler = IntelligentTaskScheduler(configuration: configuration) { [coordinator] in
            coordinator.currentPolicy.concurrency
        }
        let memoryResources = MemoryResourceManager(capabilities: devices.capabilities)
        let stability = ApplicationStabilityManager(
            launchHealth: LaunchHealthMonitor(store: defaults, threshold: configuration.crashLoopThreshold)
        )
        self.devices = devices
        self.coordinator = coordinator
        self.monitor = monitor
        self.scheduler = scheduler
        self.memoryResources = memoryResources
        self.stability = stability
        thermal = ThermalManagementSystem(coordinator: coordinator)
        energy = EnergyEfficiencyManager(coordinator: coordinator)
        cpu = CPUResourceManager(coordinator: coordinator)
        memoryPressure = MemoryPressureManager(coordinator: coordinator, resources: memoryResources)
        lifecycle = ApplicationLifecycleManager(coordinator: coordinator)
        #if canImport(UIKit) && !os(watchOS)
        background = BackgroundExecutionManager(coordinator: coordinator, host: ApplicationBackgroundTaskHost())
        #else
        background = BackgroundExecutionManager(coordinator: coordinator, host: nil)
        #endif
        startup = StartupOptimizationManager(scheduler: scheduler, safeMode: stability.isCrashLooping)
        intelligence = IntelligenceResourceManager(
            coordinator: coordinator,
            scheduler: scheduler,
            store: DefaultsIntelligenceSignatureStore(defaults: defaults)
        )
        rendering = RenderingOptimizationSystem(coordinator: coordinator)
        gpu = GPUResourceManager(coordinator: coordinator)
        audioResources = AudioResourceManager(coordinator: coordinator)
        audio = AudioEngineOptimizationSystem(coordinator: coordinator, monitor: monitor)
        network = NetworkEfficiencyManager(coordinator: coordinator)
        storage = StorageOptimizationManager(coordinator: coordinator)
        database = DatabasePerformanceManager()
        recovery = ResourceRecoveryManager()
        diagnostics = PerformanceDiagnosticsManager(configuration: configuration, directory: diagnosticsDirectory)
        regression = PerformanceRegressionDetector.userDefaultsBacked(defaults)
    }

    func start() {
        guard !started else { return }
        started = true
        wireDiagnostics()
        observation = coordinator.observe { [weak self] policy, state in
            self?.policyDidChange(policy, state: state)
        }
        thermal.start()
        energy.start()
        memoryPressure.start()
        lifecycle.start()
        rendering.start()
        gpu.start()
        audio.start()
        if stability.isCrashLooping {
            diagnostics.log(.stability, "safe startup: \(stability.previousUnstableLaunches) launches ended before becoming stable")
        }
    }

    func firstFrameDidRender(measuresLaunch: Bool = true) {
        devices.refresh()
        let capabilities = devices.capabilities
        memoryResources.updateBudget(capabilities: capabilities)
        coordinator.update { $0.capabilities = capabilities }
        startup.markFirstFrame()
        lifecycle.markLaunchCompleted()
        if measuresLaunch {
            if let launch = startup.processLaunchMilliseconds {
                monitor.record(.coldLaunch, value: launch)
            } else if let firstFrame = startup.firstFrameMilliseconds {
                monitor.record(.coldLaunch, value: firstFrame, provenance: .estimated)
            }
        }
        cpu.resumeSampling()
        let interval = configuration.stableLaunchInterval
        stabilityTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            self?.stability.markLaunchStable()
        }
        Task { [storage] in await storage.refresh() }
    }

    var cacheBudgets: CacheBudgets {
        CacheBudgetPlanner.budgets(
            capabilities: coordinator.state.capabilities,
            availableStorageBytes: storage.availableBytes,
            storage: coordinator.state.storage,
            scale: coordinator.policy.cacheBudgetScale
        )
    }

    func snapshot() async -> PerformanceSnapshot {
        let schedulerDiagnostics = await scheduler.diagnostics()
        return PerformanceSnapshot(
            state: coordinator.state,
            policy: coordinator.policy,
            policyTransitions: coordinator.policyTransitionCount,
            reportedThermal: thermal.reportedLevel,
            footprintBytes: MemoryFootprint.currentBytes(),
            availableMemoryBytes: MemoryFootprint.availableBytes(),
            memoryBudget: memoryResources.budget,
            memoryWarnings: memoryPressure.warningCount + memoryPressure.criticalCount,
            memoryReclaims: memoryResources.reclaimCount,
            cpuPercent: cpu.lastPercent,
            cpuSampleInterval: cpu.sampleInterval,
            availableStorageBytes: storage.availableBytes,
            cacheBudgets: cacheBudgets,
            scheduler: schedulerDiagnostics,
            metrics: monitor.allSummaries(),
            audio: audio.counters,
            activeEngines: audioResources.activeEngines,
            persistence: database.snapshot(),
            circuitBreakers: stability.breakerStates(),
            startupTasks: startup.taskRecords,
            essentialStartupMilliseconds: startup.essentialMilliseconds,
            firstFrameMilliseconds: startup.firstFrameMilliseconds,
            processLaunchMilliseconds: startup.processLaunchMilliseconds,
            isSafeStartup: startup.isSafeMode,
            backgroundTasksCompleted: background.completedCount,
            backgroundTasksExpired: background.expiredCount,
            events: diagnostics.events()
        )
    }

    private func policyDidChange(_ policy: PerformancePolicy, state: PerformanceState) {
        Task { [scheduler] in await scheduler.policyDidChange() }
        let lifecycle = state.lifecycle
        guard lifecycle != lastLifecycle else { return }
        lastLifecycle = lifecycle
        switch lifecycle {
        case .backgroundIdle, .backgroundPlayback:
            if lifecycle == .backgroundIdle {
                stabilityTask?.cancel()
                stability.markLaunchStable()
            }
            // Foreground sampling pauses in the background. A separate, slow
            // watchdog still reads CPU every 15 s so runaway background work
            // is stopped before iOS ends the app.
            cpu.suspendSampling()
            startBackgroundCPUGuard()
        case .foregroundInteractive, .foregroundIdle, .foregroundPlayback:
            stopBackgroundCPUGuard()
            cpu.resumeSampling()
        case .launching:
            break
        }
    }

    /// Low-frequency CPU safeguard for background execution. It only reads
    /// process CPU time every 15 s and escalates the shared CPU protection
    /// level, which pauses optional background lanes and frees caches.
    private func startBackgroundCPUGuard() {
        guard backgroundGuardTask == nil else { return }
        backgroundSampler.reset()
        backgroundSafeguard.reset()
        if let cpuTime = ProcessCPUTime.current() {
            _ = backgroundSampler.sample(cpuTime: cpuTime, wallTime: SystemPerformanceClock().now)
        }
        backgroundGuardTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15), tolerance: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                self.sampleBackgroundCPU()
            }
        }
    }

    private func stopBackgroundCPUGuard() {
        backgroundGuardTask?.cancel()
        backgroundGuardTask = nil
        backgroundSampler.reset()
        backgroundSafeguard.reset()
    }

    private func sampleBackgroundCPU() {
        guard let cpuTime = ProcessCPUTime.current() else { return }
        let now = SystemPerformanceClock().now
        guard let percent = backgroundSampler.sample(cpuTime: cpuTime, wallTime: now) else { return }
        let lifecycle = coordinator.state.lifecycle
        let level = backgroundSafeguard.ingest(percent: percent, lifecycle: lifecycle)
        guard coordinator.state.context.cpuProtection != level else { return }
        if level >= .protected {
            diagnostics.log(.energy, "background cpu guard level \(level.rawValue) at \(Int(percent))%")
        }
        coordinator.update { $0.context.cpuProtection = level }
    }

    private func reportRegression(_ verdict: RegressionVerdict) {
        let now = SystemPerformanceClock().now
        if let last = lastRegressionLog[verdict.metric], now - last < Self.regressionLogInterval { return }
        lastRegressionLog[verdict.metric] = now
        let baseline = verdict.baseline.map { String(format: "%.1f", $0) } ?? "none"
        diagnostics.log(
            .regression,
            "\(verdict.metric.rawValue) \(String(format: "%.1f", verdict.value)) status \(verdict.status.rawValue) baseline \(baseline)"
        )
    }

    private func wireDiagnostics() {
        let diagnostics = self.diagnostics
        let monitor = self.monitor
        let regression = self.regression
        coordinator.onPolicyTransition = { previous, current in
            guard previous.profile != current.profile || previous.lifecycle != current.lifecycle else { return }
            monitor.event("PolicyTransition")
            diagnostics.log(
                .policy,
                "\(previous.profile.rawValue)/\(previous.lifecycle.rawValue) -> \(current.profile.rawValue)/\(current.lifecycle.rawValue)"
            )
        }
        thermal.onLevelChange = { previous, current, reported in
            monitor.event("ThermalTransition")
            diagnostics.log(.thermal, "effective \(previous) -> \(current) (system reports \(reported))")
        }
        energy.onChange = { _, current in
            diagnostics.log(.energy, "low power \(current.isLowPowerMode), power source \(current.battery.charge.rawValue)")
        }
        memoryPressure.onPressure = { level, footprint in
            let megabytes = footprint.map { "\($0 / 1_048_576) MB" } ?? "unavailable"
            diagnostics.log(.memory, "pressure \(level), footprint \(megabytes)")
        }
        memoryResources.onReclaim = { tier, participants in
            diagnostics.log(.memory, "reclaimed through \(tier) (\(participants) participants)")
        }
        network.onTransition = { _, current in
            diagnostics.log(.network, "online \(current.isOnline), expensive \(current.isExpensive), constrained \(current.isConstrained)")
        }
        storage.onLevelChange = { level, bytes in
            let megabytes = bytes.map { "\($0 / 1_048_576) MB" } ?? "unavailable"
            diagnostics.log(.storage, "storage \(level), available \(megabytes)")
        }
        gpu.onRelease = { reason, surfaces in
            diagnostics.log(.cache, "released \(surfaces) rendering resources (\(reason))")
        }
        audio.onEvent = { message in
            diagnostics.log(.audio, message)
        }
        audioResources.onCompetingPlaybackEngines = { engines in
            diagnostics.log(.audio, "competing playback engines: \(engines.count)")
        }
        background.onExpiration = { name in
            diagnostics.log(.background, "expired: \(name)")
        }
        startup.onStageFinished = { stage in
            diagnostics.log(.startup, "stage finished: \(stage)")
        }
        stability.onCircuitOpened = { service, trips in
            diagnostics.log(.stability, "circuit opened: \(service) (trip \(trips))")
        }
        database.onSlowOperation = { store, seconds in
            diagnostics.log(.storage, "slow write: \(store) \(Int(seconds * 1_000)) ms")
        }
        monitor.onRecord = { [weak self] metric, value in
            guard PerformanceTargets.target(for: metric) != nil else { return }
            let verdict = regression.evaluate(metric, value: value)
            guard verdict.needsAttention else { return }
            Task { @MainActor in self?.reportRegression(verdict) }
        }
        lifecycle.onResumeMeasured = { milliseconds in
            monitor.record(.warmLaunch, value: milliseconds, provenance: .estimated)
        }
        cpu.onProtectionChange = { [weak self] previous, current, lifecycle in
            guard let self else { return }
            self.monitor.event("CPUProtection")
            self.diagnostics.log(
                .energy,
                "cpu guard \(previous.rawValue) -> \(current.rawValue) (\(lifecycle.rawValue))"
            )
        }
        cpu.onSample = { [weak self] percent, lifecycle in
            guard let self else { return }
            switch lifecycle {
            case .foregroundIdle: monitor.record(.idleCPU, value: percent)
            case .backgroundPlayback: monitor.record(.backgroundPlaybackCPU, value: percent)
            case .foregroundInteractive, .foregroundPlayback: monitor.record(.foregroundCPU, value: percent)
            case .launching, .backgroundIdle: break
            }
            guard let footprint = MemoryFootprint.currentBytes() else { return }
            let megabytes = Double(footprint) / 1_048_576
            switch lifecycle {
            case .foregroundIdle: monitor.record(.foregroundIdleMemory, value: megabytes)
            case .foregroundPlayback, .backgroundPlayback: monitor.record(.playbackMemory, value: megabytes)
            default: break
            }
            self.memoryPressure.evaluateFootprint(footprint)
        }
    }
}
