import Foundation
import os

final class SearchWorkloadGovernor: Sendable {
    static let shared = SearchWorkloadGovernor()

    private struct State: Sendable {
        var inputs = SearchWorkloadInputs.standard
        var policy = SearchWorkloadPolicy.standard
        var subscribers: [UUID: AsyncStream<SearchWorkloadPolicy>.Continuation] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    init(inputs: SearchWorkloadInputs = .standard) {
        state.withLock {
            $0.inputs = inputs
            $0.policy = Self.resolve(inputs)
        }
    }

    var policy: SearchWorkloadPolicy {
        state.withLock { $0.policy }
    }

    var inputs: SearchWorkloadInputs {
        state.withLock { $0.inputs }
    }

    func update(_ inputs: SearchWorkloadInputs) {
        let resolved = Self.resolve(inputs)
        let change: (subscribers: [AsyncStream<SearchWorkloadPolicy>.Continuation], thermalChanged: Bool)? = state.withLock { state in
            let thermalChanged = state.inputs.thermalLevel != inputs.thermalLevel
            state.inputs = inputs
            guard state.policy != resolved else { return nil }
            state.policy = resolved
            return (Array(state.subscribers.values), thermalChanged)
        }
        guard let change else { return }
        if change.thermalChanged { SearchDiagnostics.shared.count(.thermalAdjustment) }
        for subscriber in change.subscribers { subscriber.yield(resolved) }
    }

    func update(_ mutate: @Sendable (inout SearchWorkloadInputs) -> Void) {
        var next = inputs
        mutate(&next)
        update(next)
    }

    func updates() -> AsyncStream<SearchWorkloadPolicy> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            let current = state.withLock { state in
                state.subscribers[id] = continuation
                return state.policy
            }
            continuation.yield(current)
            continuation.onTermination = { [weak self] _ in
                self?.state.withLock { _ = $0.subscribers.removeValue(forKey: id) }
            }
        }
    }

    static func resolve(_ inputs: SearchWorkloadInputs) -> SearchWorkloadPolicy {
        var policy = SearchWorkloadPolicy.standard
        if inputs.thermalLevel == 1 {
            policy.debounceMultiplier = 1.15
        }
        if inputs.isConstrained {
            let critical = inputs.isCritical
            policy.maxRemoteConcurrency = critical ? 1 : 2
            policy.allowsSemanticAnalysis = false
            policy.allowsIndexMaintenance = false
            policy.allowsArtworkPrefetch = false
            policy.allowsRemoteAutocomplete = !critical
            policy.debounceMultiplier = critical ? 1.8 : 1.4
            policy.retainedResultLimit = critical ? 60 : 100
            policy.cacheScale = critical ? 0.25 : 0.5
        }
        if inputs.isNetworkConstrained {
            policy.maxRemoteConcurrency = min(policy.maxRemoteConcurrency, 2)
            policy.allowsArtworkPrefetch = false
            policy.debounceMultiplier = max(policy.debounceMultiplier, 1.25)
        }
        if inputs.isAudioPlaying {
            policy.maxRemoteConcurrency = min(policy.maxRemoteConcurrency, 2)
            policy.allowsIndexMaintenance = false
        }
        if inputs.isIndexing {
            policy.allowsIndexMaintenance = false
        }
        if !inputs.isForeground {
            policy.maxRemoteConcurrency = 1
            policy.allowsSemanticAnalysis = false
            policy.allowsIndexMaintenance = false
            policy.allowsArtworkPrefetch = false
            policy.allowsRemoteAutocomplete = false
        }
        policy.maxRemoteConcurrency = max(policy.maxRemoteConcurrency, 1)
        return policy
    }

    func debounce(forQueryLength length: Int, hasCachedResult: Bool, configuration: SearchConfiguration) -> Duration {
        SearchDebouncePolicy.interval(
            queryLength: length, hasCachedResult: hasCachedResult, configuration: configuration, policy: policy
        )
    }
}
