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
        let constrained = policy.thermal >= .serious
        return BackgroundResourcePolicy(
            laneLimits: [
                .intelligence: policy.intelligenceConcurrency,
                .lyrics: policy.allowsBulkTranslation ? (relaxed ? 2 : 1) : 0,
                .vocalSeparation: policy.allowsVocalSeparation ? 1 : 0,
                .maintenance: policy.allowsMaintenance ? 1 : 0,
                .artwork: constrained ? 2 : (relaxed ? 6 : 4),
                .catalog: constrained ? 2 : 4,
                .transfers: constrained ? 2 : 4,
                .downloads: max(1, policy.downloadConcurrencyCap),
            ],
            allowsAutomaticPrefetch: policy.allowsAutomaticPrefetch,
            allowsHeavyBackgroundAI: policy.allowsBulkTranslation,
            holdsDeferrableWork: state.context.isUserInteracting,
            downloadConcurrencyCap: max(1, policy.downloadConcurrencyCap)
        )
    }

    private func publish(_ policy: PerformancePolicy, state: PerformanceState) {
        let next = Self.corePolicy(for: policy, state: state)
        guard next != lastApplied else { return }
        lastApplied = next
        policyContinuation?.yield(next)
    }
}
