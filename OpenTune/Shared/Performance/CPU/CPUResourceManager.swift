import Foundation

struct CPUUsageSampler: Sendable {
    private var lastCPUTime: TimeInterval?
    private var lastWallTime: TimeInterval?

    mutating func sample(cpuTime: TimeInterval, wallTime: TimeInterval) -> Double? {
        defer {
            lastCPUTime = cpuTime
            lastWallTime = wallTime
        }
        guard let previousCPU = lastCPUTime, let previousWall = lastWallTime else { return nil }
        let wall = wallTime - previousWall
        let cpu = cpuTime - previousCPU
        guard wall > 0.01, cpu >= 0 else { return nil }
        return cpu / wall * 100
    }

    mutating func reset() {
        lastCPUTime = nil
        lastWallTime = nil
    }
}

enum ProcessCPUTime {
    static func current() -> TimeInterval? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        let user = TimeInterval(usage.ru_utime.tv_sec) + TimeInterval(usage.ru_utime.tv_usec) / 1_000_000
        let system = TimeInterval(usage.ru_stime.tv_sec) + TimeInterval(usage.ru_stime.tv_usec) / 1_000_000
        return user + system
    }
}

struct CPUSamplingCadence: Sendable {
    private let configuration: PerformanceConfiguration
    private(set) var interval: TimeInterval
    private(set) var isContended = false
    private var hotSamples = 0
    private var calmSamples = 0
    private var idleSamples = 0

    init(configuration: PerformanceConfiguration = .standard) {
        self.configuration = configuration
        interval = configuration.cpuBaseSampleInterval
    }

    mutating func ingest(percent: Double) {
        if percent >= configuration.cpuContentionPercent {
            hotSamples += 1
            calmSamples = 0
            idleSamples = 0
            interval = configuration.cpuWatchSampleInterval
            if hotSamples >= 2 { isContended = true }
            return
        }
        hotSamples = 0
        if percent <= configuration.cpuContentionClearPercent {
            calmSamples += 1
            if calmSamples >= 2 { isContended = false }
        }
        if isContended {
            interval = configuration.cpuWatchSampleInterval
        } else if percent <= configuration.cpuIdlePercent {
            idleSamples += 1
            if idleSamples >= 3 {
                interval = min(configuration.cpuMaxSampleInterval, max(configuration.cpuBaseSampleInterval, interval * 2))
            }
        } else {
            idleSamples = 0
            interval = configuration.cpuBaseSampleInterval
        }
    }

    mutating func reset() {
        self = CPUSamplingCadence(configuration: configuration)
    }
}

/// Watches the CPU load over time and escalates protection before the app can
/// become a runaway process. The thresholds are deliberately conservative:
/// one hot frame does nothing, sustained load pauses optional work, and a
/// backgrounded app that is not playing audio gets the tightest limits.
struct CPUSafeguard: Equatable, Sendable {
    private(set) var level: CPUProtectionLevel = .normal
    private var highStreak = 0
    private var criticalStreak = 0
    private var calmStreak = 0
    private var moderateStreak = 0

    mutating func ingest(percent: Double, lifecycle: LifecycleCondition) -> CPUProtectionLevel {
        let background = lifecycle == .backgroundIdle
        let highThreshold = background ? 15.0 : 65.0
        let criticalThreshold = background ? 35.0 : 90.0
        let calmThreshold = background ? 4.0 : 25.0
        let needed = background ? 2 : 3

        func raise(_ next: CPUProtectionLevel) {
            if next > level { level = next }
        }

        if percent >= criticalThreshold {
            criticalStreak += 1
            highStreak += 1
            calmStreak = 0
            moderateStreak = 0
            if criticalStreak >= needed {
                raise(.emergency)
            } else if highStreak >= 2 {
                raise(.protected)
            } else {
                raise(.elevated)
            }
            return level
        }
        if percent >= highThreshold {
            highStreak += 1
            criticalStreak = 0
            calmStreak = 0
            moderateStreak = 0
            if highStreak >= needed {
                raise(.protected)
            } else {
                raise(.elevated)
            }
            return level
        }
        highStreak = 0
        criticalStreak = 0
        if percent <= calmThreshold {
            calmStreak += 1
            moderateStreak = 0
            if calmStreak >= 2 {
                level = .normal
                calmStreak = 0
            }
            return level
        }
        calmStreak = 0
        moderateStreak += 1
        if moderateStreak >= 5, level > .normal {
            level = CPUProtectionLevel(rawValue: level.rawValue - 1) ?? .normal
            moderateStreak = 0
        }
        return level
    }

    mutating func reset() {
        self = CPUSafeguard()
    }
}

@MainActor
final class CPUResourceManager {
    private let coordinator: PerformanceCoordinator
    private let clock: any PerformanceClock
    private let readCPUTime: @Sendable () -> TimeInterval?
    private var sampler = CPUUsageSampler()
    private var cadence: CPUSamplingCadence
    private var safeguard = CPUSafeguard()
    private var samplingTask: Task<Void, Never>?
    private(set) var lastPercent: Double?
    private(set) var protectionLevel: CPUProtectionLevel = .normal
    private(set) var recentPercents = BoundedRingBuffer<Double>(capacity: 32)
    var onSample: (@MainActor (_ percent: Double, _ lifecycle: LifecycleCondition) -> Void)?
    var onProtectionChange: (@MainActor (_ previous: CPUProtectionLevel, _ current: CPUProtectionLevel, _ lifecycle: LifecycleCondition) -> Void)?

    init(
        coordinator: PerformanceCoordinator,
        clock: any PerformanceClock = SystemPerformanceClock(),
        readCPUTime: @escaping @Sendable () -> TimeInterval? = ProcessCPUTime.current
    ) {
        self.coordinator = coordinator
        self.clock = clock
        self.readCPUTime = readCPUTime
        cadence = CPUSamplingCadence(configuration: coordinator.configuration)
    }

    var isSampling: Bool { samplingTask != nil }
    var sampleInterval: TimeInterval { cadence.interval }

    func resumeSampling() {
        guard samplingTask == nil else { return }
        sampler.reset()
        cadence.reset()
        safeguard.reset()
        protectionLevel = .normal
        if coordinator.state.context.cpuProtection != .normal {
            coordinator.update { $0.context.cpuProtection = .normal }
        }
        _ = takeSample()
        samplingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.cadence.interval else { return }
                try? await Task.sleep(for: .seconds(interval), tolerance: .seconds(interval / 5))
                guard !Task.isCancelled, let self else { return }
                _ = self.takeSample()
            }
        }
    }

    func suspendSampling() {
        samplingTask?.cancel()
        samplingTask = nil
        safeguard.reset()
        protectionLevel = .normal
        if coordinator.state.context.isCPUContended || coordinator.state.context.cpuProtection != .normal {
            coordinator.update {
                $0.context.isCPUContended = false
                $0.context.cpuProtection = .normal
            }
        }
    }

    @discardableResult
    func takeSample() -> Double? {
        guard let cpuTime = readCPUTime(),
              let percent = sampler.sample(cpuTime: cpuTime, wallTime: clock.now) else { return nil }
        lastPercent = percent
        recentPercents.append(percent)
        cadence.ingest(percent: percent)
        let contended = cadence.isContended
        let lifecycle = coordinator.state.lifecycle
        let nextLevel = safeguard.ingest(percent: percent, lifecycle: lifecycle)
        let levelChanged = nextLevel != protectionLevel
        let previousLevel = protectionLevel
        protectionLevel = nextLevel
        if coordinator.state.context.isCPUContended != contended || coordinator.state.context.cpuProtection != nextLevel {
            coordinator.update {
                $0.context.isCPUContended = contended
                $0.context.cpuProtection = nextLevel
            }
        }
        onSample?(percent, lifecycle)
        if levelChanged {
            onProtectionChange?(previousLevel, nextLevel, lifecycle)
        }
        return percent
    }
}
