import Foundation
import OpenTuneCore

/// Incrementally folds a `SearchProviderEvent` stream into a single ordered
/// candidate list. Candidates are deduplicated by entity id through
/// `SearchCandidateMerger`, each entity keeps the list of sources that
/// reported it (attribution), and the merger tracks which providers finished,
/// failed or are still in flight.
struct SearchProviderEventMerger: Sendable {
    struct Attribution: Sendable {
        /// Sources that returned this entity, in first-seen order.
        var sources: [SearchSourceID]
        /// Best rank any provider assigned, or nil for index-only candidates.
        var bestRank: Int?
    }

    struct Result: Sendable {
        var candidates: [SearchCandidate]
        var attribution: [String: Attribution]
        var completed: Set<SearchSourceID>
        var failed: [SearchSourceID: StructuredNetworkError]
        /// Providers that produced at least one page.
        var producing: Set<SearchSourceID>
    }

    private var ordered: [SearchCandidate] = []
    private var positions: [String: Int] = [:]
    private var attribution: [String: Attribution] = [:]
    private var completed: Set<SearchSourceID> = []
    private var failed: [SearchSourceID: StructuredNetworkError] = [:]
    private var producing: Set<SearchSourceID> = []

    private let merger = SearchCandidateMerger()

    init() {}

    /// True once at least `expectedProviders` sources reported `.finished`
    /// or `.failed` — the caller knows how many providers were scheduled.
    func isComplete(expectedProviders: Int) -> Bool {
        completed.count >= max(0, expectedProviders)
    }

    mutating func apply(_ event: SearchProviderEvent) {
        switch event {
        case let .page(source, page):
            producing.insert(source)
            for candidate in page.candidates {
                absorb(candidate, from: source)
            }
        case let .failed(source, error):
            failed[source] = error
            completed.insert(source)
        case let .finished(source):
            completed.insert(source)
        }
    }

    func result() -> Result {
        Result(candidates: ordered, attribution: attribution, completed: completed, failed: failed, producing: producing)
    }

    private mutating func absorb(_ candidate: SearchCandidate, from source: SearchSourceID) {
        var tagged = candidate
        tagged.sources.insert(source)
        if let position = positions[tagged.id] {
            ordered[position] = merger.merge(ordered[position], tagged)
            var record = attribution[tagged.id] ?? Attribution(sources: [], bestRank: nil)
            if !record.sources.contains(source) { record.sources.append(source) }
            if let rank = tagged.providerRank {
                record.bestRank = min(record.bestRank ?? rank, rank)
            }
            attribution[tagged.id] = record
        } else {
            positions[tagged.id] = ordered.count
            ordered.append(tagged)
            attribution[tagged.id] = Attribution(
                sources: [source],
                bestRank: tagged.providerRank
            )
        }
    }
}
