import Foundation

actor RequestCoalescer<Key: Hashable & Sendable, Value: Sendable> {
    private var inFlight: [Key: Task<Value, any Error>] = [:]
    private(set) var coalescedCount = 0
    private(set) var startedCount = 0

    init() {}

    func value(for key: Key, operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let existing = inFlight[key] {
            coalescedCount += 1
            return try await existing.value
        }
        startedCount += 1
        let task = Task { try await operation() }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    func cancel(_ key: Key) {
        inFlight[key]?.cancel()
        inFlight[key] = nil
    }

    func cancelAll() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
    }

    var inFlightCount: Int { inFlight.count }
}

struct NetworkEfficiencyPolicy: Equatable, Sendable {
    var allowsRequests: Bool
    var allowsPrefetch: Bool
    var allowsLargeOptionalTransfers: Bool
    var maxConcurrentOptionalRequests: Int
    var retry: BackoffPolicy

    static func resolve(conditions: NetworkConditions, policy: PerformancePolicy) -> NetworkEfficiencyPolicy {
        let metered = conditions.isExpensive || conditions.isConstrained
        let optional: Int
        if !conditions.isOnline {
            optional = 0
        } else if conditions.isConstrained {
            optional = 1
        } else {
            optional = max(1, min(4, policy.concurrency.limit(for: .normal)))
        }
        return NetworkEfficiencyPolicy(
            allowsRequests: conditions.isOnline,
            allowsPrefetch: policy.allowsAutomaticPrefetch,
            allowsLargeOptionalTransfers: conditions.isOnline && !metered && policy.thermal < .serious,
            maxConcurrentOptionalRequests: optional,
            retry: metered ? BackoffPolicy(maxAttempts: 3, baseDelay: 1, maxDelay: 20) : .standard
        )
    }
}

@MainActor
final class NetworkEfficiencyManager {
    private let coordinator: PerformanceCoordinator
    private(set) var conditions = NetworkConditions()
    private(set) var transitionCount = 0
    private(set) var lastCameOnlineAt: Date?
    var onTransition: (@MainActor (_ previous: NetworkConditions, _ current: NetworkConditions) -> Void)?

    init(coordinator: PerformanceCoordinator) {
        self.coordinator = coordinator
    }

    var policy: NetworkEfficiencyPolicy {
        NetworkEfficiencyPolicy.resolve(conditions: conditions, policy: coordinator.policy)
    }

    func update(_ next: NetworkConditions) {
        guard next != conditions else { return }
        let previous = conditions
        conditions = next
        transitionCount += 1
        if next.isOnline && !previous.isOnline { lastCameOnlineAt = Date() }
        coordinator.update { $0.network = next }
        onTransition?(previous, next)
    }

    nonisolated static func retrying<T: Sendable>(
        policy: BackoffPolicy,
        isRetryable: @Sendable (any Error) -> Bool = { _ in true },
        sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        operation: @Sendable (_ attempt: Int) async throws -> T
    ) async throws -> T {
        var attempt = 1
        while true {
            try Task.checkCancellation()
            do {
                return try await operation(attempt)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard isRetryable(error), let delay = policy.delay(afterAttempt: attempt) else { throw error }
                try await sleep(delay)
                attempt += 1
            }
        }
    }
}
