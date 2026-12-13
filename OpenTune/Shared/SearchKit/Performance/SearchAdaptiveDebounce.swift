import Foundation

/// Per-keystroke debounce budget derived from measured latency percentiles: when
/// the pipeline is fast (low p50) the interval shrinks toward the floor, when the
/// tail is slow (high p95) it stretches so in-flight queries are cancelled less.
/// Falls back to the static `SearchDebouncePolicy` interval until enough samples
/// have been collected.
struct SearchAdaptiveDebounce: Sendable {
    /// Samples required before the measured latency starts influencing the interval.
    var minimumSamples = 8
    /// p95 (ms) above which the debounce starts stretching, up to `slowStretch` more.
    var slowThresholdMilliseconds: Double = 600
    /// Maximum extra multiplier applied when p95 reaches twice the slow threshold.
    var slowStretch = 0.6
    /// p50 (ms) below which the pipeline is considered cheap and the interval shrinks.
    var fastThresholdMilliseconds: Double = 80
    /// Maximum fractional shrink applied when p50 approaches zero.
    var fastShrink = 0.25
    /// Hard ceiling on the adapted interval.
    var maximum: Duration = .milliseconds(900)

    init() {}

    func interval(
        queryLength: Int,
        hasCachedResult: Bool,
        latency: SearchLatencyPercentiles,
        configuration: SearchConfiguration,
        policy: SearchWorkloadPolicy
    ) -> Duration {
        let base = SearchDebouncePolicy.interval(
            queryLength: queryLength,
            hasCachedResult: hasCachedResult,
            configuration: configuration,
            policy: policy
        )
        guard base > .zero, latency.samples >= minimumSamples else { return base }
        var factor = 1.0
        if latency.p95Milliseconds > slowThresholdMilliseconds {
            let overshoot = (latency.p95Milliseconds - slowThresholdMilliseconds) / slowThresholdMilliseconds
            factor += min(overshoot, 1) * slowStretch
        }
        if latency.p50Milliseconds < fastThresholdMilliseconds {
            factor -= fastShrink * (1 - latency.p50Milliseconds / fastThresholdMilliseconds)
        }
        var interval = base * factor
        if interval < configuration.minimumDebounce { interval = configuration.minimumDebounce }
        return min(interval, maximum)
    }
}
