import Foundation
import os

final class PerformanceObservation: Sendable {
    private let onCancel: @MainActor @Sendable () -> Void

    init(onCancel: @escaping @MainActor @Sendable () -> Void) {
        self.onCancel = onCancel
    }

    @MainActor func cancel() { onCancel() }
}

@MainActor
final class PerformanceCoordinator {
    typealias Observer = @MainActor (PerformancePolicy, PerformanceState) -> Void

    let configuration: PerformanceConfiguration
    private(set) var state: PerformanceState
    private(set) var policy: PerformancePolicy
    private(set) var policyTransitionCount = 0
    private var observers: [(id: UUID, handler: Observer)] = []
    private var isNotifying = false
    private var needsNotification = false
    private let published: OSAllocatedUnfairLock<PerformancePolicy>
    var onPolicyTransition: (@MainActor (_ previous: PerformancePolicy, _ current: PerformancePolicy) -> Void)?

    init(configuration: PerformanceConfiguration = .standard, initialState: PerformanceState = PerformanceState()) {
        self.configuration = configuration
        self.state = initialState
        let resolved = PerformancePolicy.resolve(initialState)
        self.policy = resolved
        self.published = OSAllocatedUnfairLock(initialState: resolved)
    }

    nonisolated var currentPolicy: PerformancePolicy {
        published.withLock { $0 }
    }

    @discardableResult
    func update(_ mutate: (inout PerformanceState) -> Void) -> PerformancePolicy {
        var next = state
        mutate(&next)
        guard next != state else { return policy }
        state = next
        let resolved = PerformancePolicy.resolve(next)
        guard resolved != policy else { return policy }
        let previous = policy
        policy = resolved
        policyTransitionCount += 1
        published.withLock { $0 = resolved }
        onPolicyTransition?(previous, resolved)
        notifyObservers()
        return resolved
    }

    @discardableResult
    func observe(_ handler: @escaping Observer) -> PerformanceObservation {
        let id = UUID()
        observers.append((id, handler))
        return PerformanceObservation { [weak self] in
            self?.observers.removeAll { $0.id == id }
        }
    }

    private func notifyObservers() {
        guard !isNotifying else {
            needsNotification = true
            return
        }
        isNotifying = true
        defer { isNotifying = false }
        repeat {
            needsNotification = false
            let snapshot = policy
            let stateSnapshot = state
            for observer in observers { observer.handler(snapshot, stateSnapshot) }
        } while needsNotification
    }
}
