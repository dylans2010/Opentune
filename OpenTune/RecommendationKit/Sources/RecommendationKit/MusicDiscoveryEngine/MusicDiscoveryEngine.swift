import Foundation

/// Finds unfamiliar music the user is likely to enjoy: related tracks of
/// the artists they already love and unfamiliar tracks from their top
/// genres, never random unfamiliar music just to raise a discovery
/// statistic. Everything is resolved through the application catalog.
public struct MusicDiscoveryEngine: Sendable {
    public init() {}

    public func candidates(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        catalog: any RecommendationCatalog,
        limit: Int,
        now: Date = Date()
    ) async -> [RecommendationCandidate] {
        guard limit > 0 else { return [] }
        let artists = ArtistIntelligenceSystem.seedArtists(profile: profile, now: now, limit: 3)
        let genres = GenreIntelligenceSystem.topGenres(profile: profile, now: now, limit: 2)
        let disliked = GenreIntelligenceSystem.dislikedGenres(profile: profile, now: now)

        var collected: [(source: CandidateSource, items: [MusicItem])] = []
        if let seed = request.seedItem {
            collected.append((.relatedToSeed, await catalog.relatedItems(to: seed, limit: limit * 2)))
        }
        for artist in artists {
            let related = await catalog.searchItems(
                matching: "\(artist.displayName) similar artists",
                limit: limit
            )
            collected.append((.relatedToArtist, related))
        }
        for genre in genres where !disliked.contains(genre.key) {
            let searched = await catalog.searchItems(
                matching: "\(genre.key) new releases",
                limit: limit
            )
            collected.append((.searchGenre, searched))
        }

        var seen = Set<String>()
        var results: [RecommendationCandidate] = []
        let maxCount = collected.map { $0.items.count }.max() ?? 0
        for position in 0..<maxCount {
            for entry in collected where position < entry.items.count {
                let item = entry.items[position]
                guard item.isTrack, !seen.contains(item.id) else { continue }
                guard !request.excludedItemIDs.contains(item.id) else { continue }
                guard profile.playCounts[item.id, default: 0] == 0 else { continue }
                guard !disliked.contains(item.genreKey) else { continue }
                guard ContextualIntelligenceSystem.allows(item, in: request.context) else { continue }
                seen.insert(item.id)
                results.append(RecommendationCandidate(item: item, sources: [entry.source]))
                if results.count >= limit { return results }
            }
        }
        return results
    }
}
