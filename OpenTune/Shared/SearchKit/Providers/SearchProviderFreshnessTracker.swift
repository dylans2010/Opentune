import Foundation
import OpenTuneCore

/// How trustworthy a provider's last page is, judged by age.
enum SearchResultFreshness: String, Sendable {
    /// Inside the fresh TTL — serve without hesitation.
    case fresh
    /// Past fresh but within the stale TTL — serve while revalidating.
    case stale
    /// Older than the stale TTL — do not serve.
    case expired
    /// No successful page on record.
    case unknown
}

/// Tracks the last successful response per provider and per request key so
/// the engine can decide whether a cached page is still servable.
actor SearchProviderFreshnessTracker {
    private let clock = ContinuousClock()
    private let freshTTL: Duration
    private let staleTTL: Duration
    private var lastSuccess: [SearchSourceID: ContinuousClock.Instant] = [:]
    private var lastFailure: [SearchSourceID: ContinuousClock.Instant] = [:]
    private var pageAges: [String: ContinuousClock.Instant] = [:]

    init(freshTTL: Duration = .seconds(15 * 60), staleTTL: Duration = .seconds(7 * 24 * 3600)) {
        self.freshTTL = freshTTL
        self.staleTTL = staleTTL
    }

    init(configuration: SearchConfiguration) {
        self.init(freshTTL: .seconds(configuration.resultFreshTTL), staleTTL: .seconds(configuration.resultStaleTTL))
    }

    func recordSuccess(for source: SearchSourceID, requestKey: String? = nil) {
        lastSuccess[source] = clock.now
        if let requestKey, !requestKey.isEmpty {
            pageAges[source.rawValue + "\u{1F}" + requestKey] = clock.now
        }
    }

    func recordFailure(for source: SearchSourceID) {
        lastFailure[source] = clock.now
    }

    func freshness(for source: SearchSourceID) -> SearchResultFreshness {
        freshness(since: lastSuccess[source])
    }

    /// Freshness of one previously served page identified by its request key.
    func pageFreshness(for source: SearchSourceID, requestKey: String) -> SearchResultFreshness {
        freshness(since: pageAges[source.rawValue + "\u{1F}" + requestKey])
    }

    /// Sources whose last failure is newer than their last success — likely
    /// degraded and worth deprioritizing behind healthy providers.
    func degradedSources() -> Set<SearchSourceID> {
        Set(lastFailure.compactMap { source, failedAt in
            guard let succeededAt = lastSuccess[source], succeededAt > failedAt else { return source }
            return nil
        })
    }

    func reset() {
        lastSuccess.removeAll()
        lastFailure.removeAll()
        pageAges.removeAll()
    }

    private func freshness(since instant: ContinuousClock.Instant?) -> SearchResultFreshness {
        guard let instant else { return .unknown }
        let age = clock.now - instant
        if age <= freshTTL { return .fresh }
        if age <= staleTTL { return .stale }
        return .expired
    }
}
