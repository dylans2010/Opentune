import Foundation

/// Exponential backoff for failed providers. A cooling provider is skipped for
/// an automatic request instead of being retried on every opportunity.
public actor AKAdFallbackManager {
    private let baseCooldown: TimeInterval
    private let maximumCooldown: TimeInterval
    private var failureCounts: [String: Int] = [:]
    private var cooldownUntil: [String: Date] = [:]

    public init(baseCooldown: TimeInterval = 15, maximumCooldown: TimeInterval = 300) {
        self.baseCooldown = max(1, baseCooldown)
        self.maximumCooldown = max(self.baseCooldown, maximumCooldown)
    }

    public func isAvailable(providerID: String, at date: Date = Date()) -> Bool {
        guard let until = cooldownUntil[providerID] else { return true }
        return date >= until
    }

    @discardableResult
    public func noteFailure(providerID: String, at date: Date = Date(), transient: Bool = true) -> TimeInterval {
        let count = (failureCounts[providerID] ?? 0) + 1
        failureCounts[providerID] = count
        // Non-transient failures (missing configuration, unsupported format)
        // do not trigger repeated requests either.
        let exponent = min(count - 1, 6)
        let delay = min(maximumCooldown, baseCooldown * pow(2, Double(exponent)))
        cooldownUntil[providerID] = date.addingTimeInterval(transient ? delay : maximumCooldown)
        return delay
    }

    public func noteSuccess(providerID: String) {
        failureCounts[providerID] = 0
        cooldownUntil[providerID] = nil
    }

    public func filterAvailable(_ providerIDs: [String], at date: Date = Date()) -> [String] {
        providerIDs.filter { isAvailable(providerID: $0, at: date) }
    }

    public func cooldownRemaining(providerID: String, at date: Date = Date()) -> TimeInterval {
        guard let until = cooldownUntil[providerID], until > date else { return 0 }
        return until.timeIntervalSince(date)
    }

    public func reset() {
        failureCounts.removeAll()
        cooldownUntil.removeAll()
    }
}
