import Foundation
import OpenTuneCore

actor SearchProviderRateLimiter {
    private struct Status {
        var parkedUntil: ContinuousClock.Instant?
        var consecutiveFailures = 0
    }

    static let baseBackoff = Duration.milliseconds(300)
    static let maximumRetries = 1
    static let circuitThreshold = 3
    static let circuitBasePark: Double = 5
    static let maximumCircuitPark: Double = 60
    static let defaultRateLimitPark: Double = 20
    static let maximumRateLimitPark: Double = 300

    private let clock = ContinuousClock()
    private var statuses: [SearchSourceID: Status] = [:]

    func parkedError(for source: SearchSourceID) -> StructuredNetworkError? {
        guard let deadline = statuses[source]?.parkedUntil else { return nil }
        let now = clock.now
        guard deadline > now else {
            statuses[source]?.parkedUntil = nil
            return nil
        }
        let remaining = Int((deadline - now).components.seconds) + 1
        return .rateLimited(retryAfterSeconds: remaining)
    }

    func recordSuccess(for source: SearchSourceID) {
        guard statuses[source] != nil else { return }
        statuses[source] = nil
    }

    func recordFailure(for source: SearchSourceID, error: StructuredNetworkError) {
        var status = statuses[source] ?? Status()
        switch error {
        case let .rateLimited(retryAfterSeconds):
            status.consecutiveFailures += 1
            let exponent = Double(min(status.consecutiveFailures - 1, 4))
            let fallback = Self.defaultRateLimitPark * pow(2, exponent)
            let seconds = retryAfterSeconds.map { Double(max($0, 1)) } ?? fallback
            status.parkedUntil = clock.now + .seconds(min(seconds, Self.maximumRateLimitPark))
        case .timeout, .serverError:
            status.consecutiveFailures += 1
            if status.consecutiveFailures >= Self.circuitThreshold {
                let exponent = Double(min(status.consecutiveFailures - Self.circuitThreshold, 6))
                let seconds = min(Self.circuitBasePark * pow(2, exponent), Self.maximumCircuitPark)
                status.parkedUntil = clock.now + .seconds(seconds)
            }
        default:
            return
        }
        statuses[source] = status
    }

    func reset() {
        statuses.removeAll()
    }

    static func backoffDelay(forAttempt attempt: Int) -> Duration {
        let exponent = Double(min(max(attempt, 0), 6))
        let jitter = Double.random(in: 0.75...1.25)
        return baseBackoff * (pow(2, exponent) * jitter)
    }
}
