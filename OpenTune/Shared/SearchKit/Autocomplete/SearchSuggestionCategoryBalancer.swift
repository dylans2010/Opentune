import Foundation

/// Coarse buckets used to keep suggestion lists diverse.
enum SearchSuggestionBucket: String, Hashable, Sendable, CaseIterable {
    case artist
    case song
    case album
    case playlist
    case query
    case other
}

/// Rebalances a suggestion list so one bucket (usually plain query texts) cannot
/// starve entity suggestions. Buckets take turns in first-seen (priority) order,
/// and no bucket may exceed `maximumShare` of the slots while other buckets still
/// have entries — remaining slots drain greedily once alternatives run out.
struct SearchSuggestionCategoryBalancer: Sendable {
    /// Largest share of the slots a single bucket may take while alternatives exist.
    var maximumShare: Double

    init(maximumShare: Double = 0.5) {
        self.maximumShare = min(max(maximumShare, 0.2), 1)
    }

    func bucket(of suggestion: SearchSuggestion) -> SearchSuggestionBucket {
        guard let entity = suggestion.entity else { return .query }
        switch entity.kind {
        case .artist: return .artist
        case .song: return .song
        case .album: return .album
        case .playlist: return .playlist
        case .radioStation, .musicMetadata: return .other
        }
    }

    func balance(_ suggestions: [SearchSuggestion], limit: Int) -> [SearchSuggestion] {
        guard limit > 0, !suggestions.isEmpty else { return [] }
        var pools: [SearchSuggestionBucket: [SearchSuggestion]] = [:]
        var order: [SearchSuggestionBucket] = []
        for suggestion in suggestions {
            let bucket = bucket(of: suggestion)
            if pools[bucket] == nil { order.append(bucket) }
            pools[bucket, default: []].append(suggestion)
        }
        let cap = max(Int((Double(limit) * maximumShare).rounded(.up)), 1)
        var counts: [SearchSuggestionBucket: Int] = [:]
        var result: [SearchSuggestion] = []
        result.reserveCapacity(min(limit, suggestions.count))

        // Pass 1: capped round-robin across buckets in priority order.
        while result.count < limit {
            var progressed = false
            for bucket in order {
                if result.count == limit { break }
                guard let pool = pools[bucket], !pool.isEmpty else { continue }
                if (counts[bucket] ?? 0) >= cap { continue }
                result.append(pools[bucket]!.removeFirst())
                counts[bucket, default: 0] += 1
                progressed = true
            }
            if !progressed { break }
        }
        // Pass 2: alternatives ran out — drain whatever remains, priority order.
        if result.count < limit {
            for bucket in order {
                while result.count < limit, let next = pools[bucket]?.first {
                    result.append(next)
                    pools[bucket]?.removeFirst()
                }
            }
        }
        return result
    }
}
