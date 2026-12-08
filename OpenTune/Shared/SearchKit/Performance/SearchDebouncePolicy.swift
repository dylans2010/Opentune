import Foundation

enum SearchDebouncePolicy {
    static let shortQueryLength = 2
    static let shortQueryFactor = 1.5
    static let maximumMultiplier = 3.0

    static func interval(
        queryLength length: Int,
        hasCachedResult: Bool,
        configuration: SearchConfiguration,
        policy: SearchWorkloadPolicy
    ) -> Duration {
        guard length > 0 else { return .zero }
        let multiplier = min(max(policy.debounceMultiplier, 1), maximumMultiplier)
        if hasCachedResult { return configuration.minimumDebounce * multiplier }
        let base = length <= shortQueryLength ? configuration.baseDebounce * shortQueryFactor : configuration.baseDebounce
        return max(base * multiplier, configuration.minimumDebounce)
    }
}
