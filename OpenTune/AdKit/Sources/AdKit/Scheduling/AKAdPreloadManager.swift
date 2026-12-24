import Foundation

/// Deduplicates concurrent preloads and throttles repeated attempts for the
/// same placement and format so AdKit never floods the network.
public actor AKAdPreloadManager {
    private let clock: @Sendable () -> Date
    private var inFlight: [String: Task<AKAdResponse, Error>] = [:]
    private var lastAttemptAt: [String: Date] = [:]
    private var minimumRetryInterval: TimeInterval = 5

    public init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    public func configure(minimumRetryInterval: TimeInterval) {
        self.minimumRetryInterval = max(0, minimumRetryInterval)
    }

    public func preload(
        key: String,
        load: @escaping @Sendable () async throws -> AKAdResponse
    ) async throws -> AKAdResponse {
        if let existing = inFlight[key] {
            return try await existing.value
        }
        let now = clock()
        if let last = lastAttemptAt[key], now.timeIntervalSince(last) < minimumRetryInterval {
            throw AKAdError.frequencyCapped("preload throttle")
        }
        lastAttemptAt[key] = now
        let task = Task<AKAdResponse, Error> {
            try await load()
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    public func isPreloading(key: String) -> Bool {
        inFlight[key] != nil
    }

    public func cancelAll() {
        for (_, task) in inFlight {
            task.cancel()
        }
        inFlight.removeAll()
        lastAttemptAt.removeAll()
    }

    public func resetThrottle() {
        lastAttemptAt.removeAll()
    }
}
