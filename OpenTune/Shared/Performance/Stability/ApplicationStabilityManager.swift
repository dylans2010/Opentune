import Foundation
import os

struct CircuitBreaker: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case closed
        case open(until: TimeInterval)
        case halfOpen
    }

    struct Configuration: Equatable, Sendable {
        var failureThreshold = 3
        var baseCooldown: TimeInterval = 30
        var maxCooldown: TimeInterval = 900
        var multiplier: Double = 2
    }

    let configuration: Configuration
    private(set) var state: State = .closed
    private(set) var consecutiveFailures = 0
    private(set) var tripCount = 0
    private var consecutiveTrips = 0

    init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    mutating func allowsRequest(now: TimeInterval) -> Bool {
        switch state {
        case .closed:
            return true
        case .halfOpen:
            return false
        case .open(let until):
            guard now >= until else { return false }
            state = .halfOpen
            return true
        }
    }

    mutating func recordSuccess() {
        state = .closed
        consecutiveFailures = 0
        consecutiveTrips = 0
    }

    mutating func recordFailure(now: TimeInterval) {
        consecutiveFailures += 1
        let probing = state == .halfOpen
        guard probing || consecutiveFailures >= configuration.failureThreshold else { return }
        consecutiveTrips += 1
        tripCount += 1
        let cooldown = min(
            configuration.maxCooldown,
            configuration.baseCooldown * pow(max(1, configuration.multiplier), Double(consecutiveTrips - 1))
        )
        state = .open(until: now + cooldown)
    }
}

struct CircuitOpenError: Error, Equatable {
    var service: String
}

protocol LaunchHealthStore: AnyObject, Sendable {
    func integer(forKey key: String) -> Int
    func set(_ value: Int, forKey key: String)
}

extension UserDefaults: LaunchHealthStore {}

struct LaunchHealthMonitor: Sendable {
    static let unstableLaunchesKey = "performance.stability.unstableLaunches"

    private let store: any LaunchHealthStore
    private let threshold: Int
    let isCrashLooping: Bool
    let previousUnstableLaunches: Int

    init(store: any LaunchHealthStore, threshold: Int) {
        self.store = store
        self.threshold = max(1, threshold)
        previousUnstableLaunches = max(0, store.integer(forKey: Self.unstableLaunchesKey))
        isCrashLooping = previousUnstableLaunches >= self.threshold
        store.set(min(previousUnstableLaunches + 1, self.threshold * 4), forKey: Self.unstableLaunchesKey)
    }

    func markStable() {
        store.set(0, forKey: Self.unstableLaunchesKey)
    }
}

enum PersistedStateValidator {
    static func index(_ index: Int, count: Int) -> Int? {
        count > 0 && index >= 0 && index < count ? index : nil
    }

    static func clampedIndex(_ index: Int, count: Int) -> Int {
        count > 0 ? min(max(0, index), count - 1) : 0
    }

    static func finite(_ value: Double, default fallback: Double = 0) -> Double {
        value.isFinite ? value : fallback
    }

    static func position(_ value: Double, duration: Double?) -> Double {
        let safe = max(0, finite(value))
        guard let duration, duration.isFinite, duration > 0 else { return safe }
        return min(safe, duration)
    }
}

final class ApplicationStabilityManager: Sendable {
    private struct Storage {
        var breakers: [String: CircuitBreaker] = [:]
        var configurations: [String: CircuitBreaker.Configuration] = [:]
    }

    private let storage = OSAllocatedUnfairLock(initialState: Storage())
    private let clock: any PerformanceClock
    private let launchHealth: LaunchHealthMonitor
    var isCrashLooping: Bool { launchHealth.isCrashLooping }
    var previousUnstableLaunches: Int { launchHealth.previousUnstableLaunches }
    var onCircuitOpened: (@Sendable (_ service: String, _ trips: Int) -> Void)? {
        get { circuitOpenedHandler.withLock { $0 } }
        set { circuitOpenedHandler.withLock { $0 = newValue } }
    }
    private let circuitOpenedHandler = OSAllocatedUnfairLock<(@Sendable (String, Int) -> Void)?>(initialState: nil)

    init(
        clock: any PerformanceClock = SystemPerformanceClock(),
        launchHealth: LaunchHealthMonitor
    ) {
        self.clock = clock
        self.launchHealth = launchHealth
    }

    func markLaunchStable() { launchHealth.markStable() }

    func configure(_ service: String, _ configuration: CircuitBreaker.Configuration) {
        storage.withLock { $0.configurations[service] = configuration }
    }

    func allows(_ service: String) -> Bool {
        let now = clock.now
        return storage.withLock { storage in
            var breaker = storage.breakers[service] ?? CircuitBreaker(configuration: storage.configurations[service] ?? .init())
            let allowed = breaker.allowsRequest(now: now)
            storage.breakers[service] = breaker
            return allowed
        }
    }

    func recordSuccess(_ service: String) {
        storage.withLock { storage in
            guard var breaker = storage.breakers[service] else { return }
            breaker.recordSuccess()
            storage.breakers[service] = breaker
        }
    }

    func recordFailure(_ service: String) {
        let now = clock.now
        let opened: Int? = storage.withLock { storage in
            var breaker = storage.breakers[service] ?? CircuitBreaker(configuration: storage.configurations[service] ?? .init())
            let before = breaker.tripCount
            breaker.recordFailure(now: now)
            storage.breakers[service] = breaker
            return breaker.tripCount > before ? breaker.tripCount : nil
        }
        if let opened { onCircuitOpened?(service, opened) }
    }

    func guarded<T: Sendable>(_ service: String, operation: @Sendable () async throws -> T) async throws -> T {
        guard allows(service) else { throw CircuitOpenError(service: service) }
        do {
            let value = try await operation()
            recordSuccess(service)
            return value
        } catch is CancellationError {
            releaseProbe(service)
            throw CancellationError()
        } catch {
            recordFailure(service)
            throw error
        }
    }

    func breakerStates() -> [String: CircuitBreaker.State] {
        storage.withLock { $0.breakers.mapValues(\.state) }
    }

    func recordInconclusive(_ service: String) {
        releaseProbe(service)
    }

    private func releaseProbe(_ service: String) {
        let now = clock.now
        storage.withLock { storage in
            guard var breaker = storage.breakers[service], breaker.state == .halfOpen else { return }
            breaker.reopenAfterAbandonedProbe(now: now)
            storage.breakers[service] = breaker
        }
    }
}

extension CircuitBreaker {
    mutating func reopenAfterAbandonedProbe(now: TimeInterval) {
        guard state == .halfOpen else { return }
        state = .open(until: now)
    }
}
