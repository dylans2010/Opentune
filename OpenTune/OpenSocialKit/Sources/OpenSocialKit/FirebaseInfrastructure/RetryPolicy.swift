import Foundation

/// Configurable exponential backoff policy with jitter for transient network/Firebase failures.
public struct RetryPolicy: Sendable, Equatable {
    public var maxAttempts: Int
    public var baseDelaySeconds: TimeInterval
    public var maxDelaySeconds: TimeInterval
    public var jitterFraction: Double

    public static let `default` = RetryPolicy()

    public init(
        maxAttempts: Int = 4,
        baseDelaySeconds: TimeInterval = 0.35,
        maxDelaySeconds: TimeInterval = 12.0,
        jitterFraction: Double = 0.25
    ) {
        self.maxAttempts = max(1, maxAttempts)
        self.baseDelaySeconds = max(0.01, baseDelaySeconds)
        self.maxDelaySeconds = max(self.baseDelaySeconds, maxDelaySeconds)
        self.jitterFraction = min(1.0, max(0.0, jitterFraction))
    }

    /// Computes the delay before retry attempt `attempt` (1-indexed: 1 is first retry).
    public func delay(forAttempt attempt: Int, randomUnit: Double = Double.random(in: 0...1)) -> TimeInterval {
        let exponent = max(0, attempt - 1)
        let raw = min(maxDelaySeconds, baseDelaySeconds * pow(2.0, Double(exponent)))
        let jitterRange = raw * jitterFraction
        let offset = (randomUnit * 2.0 - 1.0) * jitterRange
        return max(0.01, raw + offset)
    }

    /// Executes `operation` with exponential backoff whenever `shouldRetry` returns true.
    public func execute<T: Sendable>(
        shouldRetry: @Sendable (Error) -> Bool = Self.defaultShouldRetry,
        operation: @Sendable () async throws -> T
    ) async throws -> T {
        var attempt = 0
        var lastError: Error?

        while attempt < maxAttempts {
            try Task.checkCancellation()
            attempt += 1
            do {
                return try await operation()
            } catch is CancellationError {
                throw SocialError.cancelled
            } catch {
                lastError = error
                guard attempt < maxAttempts, shouldRetry(error) else {
                    throw error
                }
                let sleepSeconds = delay(forAttempt: attempt)
                try await Task.sleep(nanoseconds: UInt64(sleepSeconds * 1_000_000_000))
            }
        }

        throw lastError ?? SocialError.networkUnavailable
    }

    public static func defaultShouldRetry(_ error: Error) -> Bool {
        if let social = error as? SocialError {
            return social.isRetryable
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet,
                 NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
                return true
            default:
                return false
            }
        }
        return false
    }
}

/// Coalesces concurrent identical requests by key so duplicate network reads share one in-flight task.
public actor RequestDeduplicator<Key: Hashable & Sendable, Value: Sendable> {
    private var inFlight: [Key: Task<Value, Error>] = [:]

    public init() {}

    public func run(
        key: Key,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        if let existing = inFlight[key] {
            return try await existing.value
        }

        let task = Task<Value, Error> {
            try await operation()
        }
        inFlight[key] = task

        do {
            let value = try await task.value
            inFlight.removeValue(forKey: key)
            return value
        } catch {
            inFlight.removeValue(forKey: key)
            throw error
        }
    }

    public func cancelAll() {
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
    }
}
