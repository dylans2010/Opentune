import Foundation

struct PerformancePolicy: Equatable, Sendable {
    var profile: ResourceProfile
    var lifecycle: LifecycleCondition
    var thermal: ThermalLevel
    var concurrency: ConcurrencyLimits
    var expensiveOperationLimit: Int
    var intelligenceConcurrency: Int
    var downloadConcurrencyCap: Int
    var allowsDiscretionaryIntelligence: Bool
    var allowsLibraryIndexing: Bool
    var allowsBulkTranslation: Bool
    var allowsVocalSeparation: Bool
    var allowsAutomaticPrefetch: Bool
    var allowsAutomaticDownloads: Bool
    var allowsMaintenance: Bool
    var allowsAnimatedArtwork: Bool
    var allowsDecorativeAnimation: Bool
    var decorativeFrameRateCap: Int?
    var cacheBudgetScale: Double
    var shouldReleaseInactiveResources: Bool

    func admits(_ priority: WorkloadPriority) -> Bool {
        concurrency.limit(for: priority) > 0
    }

    static func resolve(_ state: PerformanceState) -> PerformancePolicy {
        let profile = profile(for: state)
        var limits = ConcurrencyResourceManager.limits(profile: profile, capabilities: state.capabilities)
        let lifecycle = state.lifecycle

        func cap(_ priority: WorkloadPriority, _ value: Int) {
            limits.perPriority[priority] = min(limits.perPriority[priority] ?? 0, value)
        }

        if state.isPlaybackStarting {
            cap(.low, 0)
            cap(.discretionary, 0)
        }
        if state.context.isUserInteracting || lifecycle == .launching {
            cap(.discretionary, 0)
        }
        let cpuProtection = state.context.cpuProtection
        let cpuGuarded = cpuProtection >= .protected
        let cpuEmergency = cpuProtection >= .emergency
        if state.context.isCPUContended || cpuProtection >= .elevated {
            cap(.low, 1)
            cap(.discretionary, 0)
        }
        if cpuGuarded {
            cap(.normal, 1)
            cap(.low, 1)
            cap(.discretionary, 0)
        }
        if cpuEmergency {
            cap(.normal, 1)
            cap(.low, 0)
            cap(.discretionary, 0)
        }
        switch lifecycle {
        case .backgroundPlayback:
            cap(.normal, 2)
            cap(.low, 1)
            cap(.discretionary, 0)
        case .backgroundIdle:
            cap(.normal, 2)
            cap(.low, 1)
            cap(.discretionary, 0)
        default:
            break
        }

        let lowAdmitted = (limits.perPriority[.low] ?? 0) > 0
        let discretionaryAdmitted = (limits.perPriority[.discretionary] ?? 0) > 0
        let thermalAllowsOptional = state.thermal < .serious
        let memoryCalm = state.memoryPressure == .normal
        let foreground = state.isForeground
        let energyAllowsOptional = !state.isLowPowerMode && !state.battery.isLow
        let opportunisticEnergy = state.battery.isOnExternalPower || (energyAllowsOptional && (state.battery.level ?? 1) > 0.3)

        let intelligenceConcurrency: Int
        if !thermalAllowsOptional || state.memoryPressure == .critical || cpuGuarded {
            intelligenceConcurrency = 0
        } else if state.thermal == .fair || !memoryCalm || state.isPlaying || state.isLowPowerMode || profile == .energyEfficient {
            intelligenceConcurrency = lowAdmitted ? 1 : 0
        } else {
            intelligenceConcurrency = lowAdmitted ? 2 : 0
        }

        let downloadCap: Int
        switch state.thermal {
        case .nominal: downloadCap = state.memoryPressure == .normal ? 3 : 1
        case .fair: downloadCap = 2
        case .serious: downloadCap = 1
        case .critical: downloadCap = 0
        }

        let frameCap: Int?
        // Views run at the display's full rate (120 Hz on ProMotion). Only a real
        // thermal emergency slows animation down; the system handles Low Power Mode.
        if state.thermal >= .serious {
            frameCap = 30
        } else {
            frameCap = nil
        }

        let thermalScale: Double
        switch state.thermal {
        case .nominal, .fair: thermalScale = 1
        case .serious: thermalScale = 0.5
        case .critical: thermalScale = 0.25
        }
        let memoryScale: Double
        switch state.memoryPressure {
        case .normal: memoryScale = 1
        case .warning: memoryScale = 0.5
        case .critical: memoryScale = 0.25
        }

        return PerformancePolicy(
            profile: profile,
            lifecycle: lifecycle,
            thermal: state.thermal,
            concurrency: limits,
            expensiveOperationLimit: (state.thermal == .nominal && memoryCalm && profile != .energyEfficient) ? 2 : 1,
            intelligenceConcurrency: intelligenceConcurrency,
            downloadConcurrencyCap: state.storage == .critical ? 0 : downloadCap,
            allowsDiscretionaryIntelligence: discretionaryAdmitted && thermalAllowsOptional && memoryCalm && energyAllowsOptional && !cpuGuarded,
            allowsLibraryIndexing: lowAdmitted && thermalAllowsOptional && memoryCalm && !cpuGuarded,
            allowsBulkTranslation: lowAdmitted && thermalAllowsOptional && memoryCalm && energyAllowsOptional && !cpuGuarded,
            allowsVocalSeparation: thermalAllowsOptional && state.memoryPressure != .critical && !cpuGuarded,
            allowsAutomaticPrefetch: thermalAllowsOptional && memoryCalm && energyAllowsOptional
                && state.network.allowsSpeculativeTransfers && state.storage == .normal && !cpuGuarded,
            allowsAutomaticDownloads: state.thermal < .critical && state.storage == .normal && state.network.isOnline,
            allowsMaintenance: discretionaryAdmitted && state.thermal <= .fair && memoryCalm && opportunisticEnergy && !cpuGuarded,
            allowsAnimatedArtwork: foreground && thermalAllowsOptional && memoryCalm && !state.isLowPowerMode && !cpuGuarded,
            allowsDecorativeAnimation: foreground && thermalAllowsOptional && !state.prefersReducedMotion && !cpuGuarded,
            decorativeFrameRateCap: frameCap,
            cacheBudgetScale: min(thermalScale, memoryScale) * (cpuEmergency ? 0.25 : (cpuGuarded ? 0.5 : 1)),
            shouldReleaseInactiveResources: state.thermal >= .serious || state.memoryPressure != .normal || lifecycle == .backgroundIdle || cpuGuarded
        )
    }

    static func profile(for state: PerformanceState) -> ResourceProfile {
        if state.thermal == .critical || state.memoryPressure == .critical { return .essentialOperations }
        if state.thermal == .serious { return .thermalProtection }
        if state.isLowPowerMode || state.battery.isLow || state.thermal == .fair
            || state.memoryPressure == .warning || state.phase == .background
            || state.capabilities.tier == .constrained {
            return .energyEfficient
        }
        if state.battery.isOnExternalPower && state.capabilities.tier == .high { return .maximumPerformance }
        return .balanced
    }
}
