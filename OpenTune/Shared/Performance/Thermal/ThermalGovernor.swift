import Foundation

struct ThermalGovernor: Sendable {
    struct Transition: Equatable, Sendable {
        var time: TimeInterval
        var reported: ThermalLevel
        var effective: ThermalLevel
    }

    private let cooldowns: [ThermalLevel: TimeInterval]
    private let flapWindow: TimeInterval
    private let flapPenalty: Double
    private var history: BoundedRingBuffer<Transition>

    private(set) var reported: ThermalLevel
    private(set) var effective: ThermalLevel
    private var recoveryStartedAt: TimeInterval?

    init(configuration: PerformanceConfiguration = .standard, initial: ThermalLevel = .nominal, now: TimeInterval = 0) {
        cooldowns = configuration.thermalRecoveryCooldown
        flapWindow = configuration.thermalFlapWindow
        flapPenalty = max(1, configuration.thermalFlapPenalty)
        history = BoundedRingBuffer(capacity: configuration.thermalHistoryLimit)
        reported = initial
        effective = initial
        history.append(Transition(time: now, reported: initial, effective: initial))
    }

    var transitions: [Transition] { history.elements }

    var trend: ThermalTrend {
        let recent = history.elements.suffix(3).map(\.reported)
        guard recent.count >= 2, let last = recent.last else { return .stable }
        let previous = recent[recent.index(before: recent.endIndex - 1)]
        if last > previous { return .rising }
        if last < previous { return .falling }
        return .stable
    }

    @discardableResult
    mutating func ingest(_ level: ThermalLevel, now: TimeInterval) -> ThermalLevel {
        let changed = level != reported
        reported = level
        if level >= effective {
            effective = level
            recoveryStartedAt = nil
        } else if recoveryStartedAt == nil {
            recoveryStartedAt = now
        }
        if changed { history.append(Transition(time: now, reported: reported, effective: effective)) }
        return evaluate(now: now)
    }

    @discardableResult
    mutating func evaluate(now: TimeInterval) -> ThermalLevel {
        guard reported < effective, let started = recoveryStartedAt else { return effective }
        guard now - started >= cooldown(for: effective, now: now) else { return effective }
        effective = effective.lower
        recoveryStartedAt = reported < effective ? now : nil
        history.append(Transition(time: now, reported: reported, effective: effective))
        return effective
    }

    func delayUntilNextRecoveryStep(now: TimeInterval) -> TimeInterval? {
        guard reported < effective, let started = recoveryStartedAt else { return nil }
        return max(0, cooldown(for: effective, now: now) - (now - started))
    }

    private func cooldown(for level: ThermalLevel, now: TimeInterval) -> TimeInterval {
        let base = cooldowns[level] ?? 30
        return recentEscalations(now: now) >= 2 ? base * flapPenalty : base
    }

    private func recentEscalations(now: TimeInterval) -> Int {
        let entries = history.elements
        var count = 0
        for index in entries.indices.dropFirst() where now - entries[index].time <= flapWindow {
            if entries[index].reported > entries[index - 1].reported { count += 1 }
        }
        return count
    }
}
