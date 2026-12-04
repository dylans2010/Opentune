import Foundation

/// Generates recommendations without network connectivity. It only
/// considers catalog items the application reports as downloaded, so an
/// explicitly offline session never receives an unplayable recommendation.
public struct OfflineRecommendationEngine: Sendable {
    public init() {}

    public func candidates(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        catalog: any RecommendationCatalog,
        limit: Int,
        now: Date = Date()
    ) async -> [RecommendationCandidate] {
        guard limit > 0 else { return [] }
        let items = await catalog.libraryItems(limit: max(limit * 4, 80))
            .filter { item in
                guard item.isTrack, item.isDownloaded else { return false }
                guard !request.excludedItemIDs.contains(item.id) else { return false }
                return true
            }
        let negatives = NegativeLearningSystem()
        let scored = items.map { item -> (MusicItem, Double) in
            guard !negatives.isExcluded(
                item,
                profile: profile,
                explicitlyExcluded: request.excludedItemIDs,
                now: now
            ) else { return (item, -1) }
            let affinity = profile.tracks.value(for: item.id, at: now)
            let artist = profile.artists.value(for: item.artistKey, at: now)
            let recency = AffinityMath.recency(lastPlayed: profile.lastPlayed[item.id], now: now)
            return (item, affinity * 0.5 + artist * 0.3 + (0.2 - recency * 0.2))
        }
        return scored
            .filter { $0.1 >= 0 }
            .sorted {
                if $0.1 != $1.1 { return $0.1 > $1.1 }
                return $0.0.id < $1.0.id
            }
            .prefix(limit)
            .map { RecommendationCandidate(item: $0.0, sources: [.library, .rediscovery]) }
    }
}
