import Foundation
import OpenTuneCore

/// Per-provider circuit state.
enum SearchCircuitState: Sendable, Equatable {
    /// Requests flow normally.
    case closed
    /// Requests are refused until the instant the circuit may probe again.
    case open(until: ContinuousClock.Instant)
    /// The cooldown elapsed; a bounded number of probe requests may pass.
    case halfOpen
}

/// Open/half-open circuit breaker per provider, complementary to the rate
/// limiter's parking: this one tracks a real state machine and admits a
/// single probe while half-open.
actor SearchProviderCircuitBreaker {
    struct Circuit: Sendable {
        var state: SearchCircuitState = .closed
        var consecutiveFailures = 0
        var halfOpenProbeInFlight = false
    }

    var failureThreshold: Int
    var cooldown: Duration

    private let clock = ContinuousClock()
    private var circuits: [SearchSourceID: Circuit] = [:]

    init(failureThreshold: Int = 3, cooldown: Duration = .seconds(20)) {
        self.failureThreshold = max(1, failureThreshold)
        self.cooldown = cooldown
    }

    /// Admit a request for the source. Returns false while the circuit is
    /// open, or while another half-open probe is already in flight.
    func admit(_ source: SearchSourceID) -> Bool {
        var circuit = circuits[source] ?? Circuit()
        defer { circuits[source] = circuit }
        switch circuit.state {
        case .closed:
            return true
        case let .open(until):
            guard clock.now >= until else { return false }
            circuit.state = .halfOpen
            circuit.halfOpenProbeInFlight = true
            return true
        case .halfOpen:
            guard !circuit.halfOpenProbeInFlight else { return false }
            circuit.halfOpenProbeInFlight = true
            return true
        }
    }

    func recordSuccess(for source: SearchSourceID) {
        circuits[source] = Circuit()
    }

    /// A failed probe reopens the circuit for another cooldown; failures in
    /// closed state count toward the threshold.
    func recordFailure(for source: SearchSourceID) {
        var circuit = circuits[source] ?? Circuit()
        defer { circuits[source] = circuit }
        circuit.halfOpenProbeInFlight = false
        circuit.consecutiveFailures += 1
        if circuit.state == .halfOpen || circuit.consecutiveFailures >= failureThreshold {
            circuit.state = .open(until: clock.now + cooldown)
        }
    }

    /// Callers that cancelled an admitted probe without a real outcome should
    /// release the slot so another probe can go.
    func releaseProbe(for source: SearchSourceID) {
        circuits[source]?.halfOpenProbeInFlight = false
    }

    func state(for source: SearchSourceID) -> SearchCircuitState {
        let state = circuits[source]?.state ?? .closed
        if case let .open(until) = state, clock.now >= until {
            return .halfOpen
        }
        return state
    }

    func reset() {
        circuits.removeAll()
    }
}
