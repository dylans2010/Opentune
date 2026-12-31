import Foundation
import OpenTuneCore

@MainActor
final class CoreResourcePolicyBridge {
    private let system: AppPerformanceSystem
    private var observation: PerformanceObservation?
    private var policyContinuation: AsyncStream<BackgroundResourcePolicy>.Continuation?
    private var applyTask: Task<Void, Never>?
    private var networkTask: Task<Void, Never>?
    private var lastApplied: BackgroundResourcePolicy?
    private var lastCPUPressure = false

    init(system: AppPerformanceSystem) {
        self.system = system
    }

    func start() {
        guard observation == nil else { return }
        let (stream, continuation) = AsyncStream<BackgroundResourcePolicy>.makeStream(bufferingPolicy: .bufferingNewest(1))
        policyContinuation = continuation
        applyTask = Task.detached(priority: .userInitiated) {
            for await policy in stream {
                await BackgroundWorkCoordinator.shared.applyResourcePolicy(policy)
            }
        }
        observation = system.coordinator.observe { [weak self] policy, state in
            self?.publish(policy, state: state)
        }
        publish(system.coordinator.policy, state: system.coordinator.state)

        let network = system.network
        networkTask = Task {
            for await status in await NetworkMonitor.shared.updates() {
                network.update(NetworkConditions(
                    isOnline: status.isConnected,
                    isExpensive: status.isExpensive,
                    isConstrained: status.isConstrained
                ))
            }
        }

        let database = system.database
        let monitor = system.monitor
        CorePerformanceHooks.setPersistenceObserver { event in
            database.record(store: event.store, seconds: event.seconds, bytes: event.bytes, succeeded: event.succeeded)
            monitor.record(.persistenceWrite, value: event.seconds * 1_000)
        }
    }

    static func corePolicy(for policy: PerformancePolicy, state: PerformanceState) -> BackgroundResourcePolicy {
        let relaxed = policy.thermal == .nominal && state.memoryPressure == .normal && policy.profile != .energyEfficient
        let cpuGuard = state.context.cpuProtection
        let cpuGuarded = cpuGuard >= .protected
        let cpuEmergency = cpuGuard >= .emergency
        let constrained = policy.thermal >= .serious || cpuGuarded
        let downloadCap = cpuEmergency ? 0 : (cpuGuarded ? 1 : max(1, policy.downloadConcurrencyCap))
        return BackgroundResourcePolicy(
            laneLimits: [
                .intelligence: cpuGuarded ? 0 : policy.intelligenceConcurrency,
                .lyrics: (cpuGuarded || !policy.allowsBulkTranslation) ? 0 : (relaxed ? 2 : 1),
                .vocalSeparation: (cpuGuarded || !policy.allowsVocalSeparation) ? 0 : 1,
                .maintenance: (cpuGuarded || !policy.allowsMaintenance) ? 0 : 1,
                .artwork: cpuGuarded ? 1 : (constrained ? 2 : (relaxed ? 6 : 4)),
                .catalog: cpuGuarded ? 1 : (constrained ? 2 : 4),
                .transfers: cpuGuarded ? 1 : (constrained ? 2 : 4),
                .downloads: downloadCap,
            ],
            allowsAutomaticPrefetch: policy.allowsAutomaticPrefetch && !cpuGuarded,
            allowsHeavyBackgroundAI: policy.allowsBulkTranslation && !cpuGuarded,
            holdsDeferrableWork: state.context.isUserInteracting || cpuGuard >= .elevated,
            downloadConcurrencyCap: downloadCap
        )
    }

    private func publish(_ policy: PerformancePolicy, state: PerformanceState) {
        let pressured = state.context.cpuProtection >= .protected
        if pressured != lastCPUPressure {
            lastCPUPressure = pressured
            Task.detached(priority: .utility) {
                await BackgroundWorkCoordinator.shared.handleCPUPressure(active: pressured)
            }
        }
        let next = Self.corePolicy(for: policy, state: state)
        guard next != lastApplied else { return }
        lastApplied = next
        policyContinuation?.yield(next)
    }
}
