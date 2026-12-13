import Foundation
import OpenTuneCore

/// Distribution summary over a provider's recent response times.
struct SearchProviderLatencySummary: Sendable {
    var samples: Int
    var average: Duration
    var median: Duration
    var p90: Duration
    var maximum: Duration
}

/// Bounded sliding-window latency recorder per provider. Feeds percentile
/// estimates to hedging and timeout decisions.
actor SearchProviderLatencyRecorder {
    static let windowSize = 48
    static let defaultEstimate = Duration.milliseconds(800)
    static let minimumHedge = Duration.milliseconds(150)
    static let maximumHedge = Duration.milliseconds(2_000)

    private var samples: [SearchSourceID: [Duration]] = [:]

    func record(_ source: SearchSourceID, duration: Duration) {
        var window = samples[source] ?? []
        window.append(duration)
        if window.count > Self.windowSize {
            window.removeFirst(window.count - Self.windowSize)
        }
        samples[source] = window
    }

    /// The `fraction`-th percentile in (0...1] over the retained window.
    /// Nearest-rank, so small windows behave predictably.
    func percentile(_ source: SearchSourceID, fraction: Double) -> Duration? {
        guard let window = samples[source], !window.isEmpty else { return nil }
        let sorted = window.sorted()
        let rank = Int((Double(sorted.count) * min(max(fraction, 0), 1)).rounded(.up))
        return sorted[max(0, rank - 1)]
    }

    func summary(for source: SearchSourceID) -> SearchProviderLatencySummary? {
        guard let window = samples[source], !window.isEmpty else { return nil }
        let sorted = window.sorted()
        let total = window.reduce(Duration.zero) { $0 + $1 }
        return SearchProviderLatencySummary(
            samples: window.count,
            average: total / window.count,
            median: sorted[sorted.count / 2],
            p90: sorted[max(0, Int((Double(sorted.count) * 0.9).rounded(.up)) - 1)],
            maximum: sorted.last ?? .zero
        )
    }

    /// A hedge delay for the provider: its p75 clamped to a sane range —
    /// long enough to let a healthy primary finish, short enough to matter.
    func hedgeDelay(for source: SearchSourceID) -> Duration {
        guard let p75 = percentile(source, fraction: 0.75) else { return Self.defaultEstimate }
        return min(max(p75, Self.minimumHedge), Self.maximumHedge)
    }

    func reset(source: SearchSourceID? = nil) {
        if let source {
            samples[source] = nil
        } else {
            samples.removeAll()
        }
    }
}
