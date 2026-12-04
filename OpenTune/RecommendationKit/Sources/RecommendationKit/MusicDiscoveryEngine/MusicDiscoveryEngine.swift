import Foundation

/// Finds unfamiliar music the user is likely to enjoy: related tracks of
/// the artists they already love and unfamiliar tracks from their top
/// genres, never random unfamiliar music just to raise a discovery
/// statistic. Everything is resolved through the application catalog.
/// Where the catalog exposes a release year, newer releases are offered
/// first; a permanently rejected recommendation is never re-served.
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
        let artists = ArtistIntelligenceSystem.seedArtists(profile: profile, now: now, limit: 5)
        let genres = GenreIntelligenceSystem.topGenres(profile: profile, now: now, limit: 2)
        let disliked = GenreIntelligenceSystem.dislikedGenres(profile: profile, now: now)
        let negatives = NegativeLearningSystem()

        var collected: [(source: CandidateSource, items: [MusicItem])] = []
        if let seed = request.seedItem {
            collected.append((.relatedToSeed, await catalog.relatedItems(to: seed, limit: limit * 2)))
        }
        for artist in artists where !artist.displayName.isEmpty {
            let related = await catalog.searchItems(
                matching: "\(artist.displayName) similar artists",
                limit: limit
            )
            collected.append((.relatedToArtist, related))
        }
        for genre in genres {
            let components = CandidateRetrievalEngine.genreComponents(genre.key)
            guard let name = components.sorted().first, !name.isEmpty else { continue }
            guard disliked.allSatisfy({ !CandidateRetrievalEngine.genreComponents($0).contains(name) }) else {
                continue
            }
            let searched = await catalog.searchItems(
                matching: "\(name) new releases",
                limit: limit
            )
            collected.append((.searchGenre, searched))
        }

        // Prefer the freshest releases each source returned (missing
        // release metadata sorts last, with the catalog id as the
        // deterministic tie-break). This is catalog data, not a
        // fabricated query hint.
        let ordered = collected.map { entry -> (source: CandidateSource, items: [MusicItem]) in
            let sorted = entry.items.sorted { lhs, rhs in
                switch (lhs.releaseYear, rhs.releaseYear) {
                case let (left?, right?) where left != right:
                    return left > right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return lhs.id < rhs.id
                }
            }
            return (entry.source, sorted)
        }

        var seen = Set<String>()
        var results: [RecommendationCandidate] = []
        let maxCount = ordered.map { $0.items.count }.max() ?? 0
        for position in 0..<maxCount {
            for entry in ordered where position < entry.items.count {
                let item = entry.items[position]
                guard item.isTrack, !seen.contains(item.id) else { continue }
                guard !request.excludedItemIDs.contains(item.id) else { continue }
                guard profile.playCounts[item.id, default: 0] == 0 else { continue }
                guard !disliked.contains(where: {
                    !CandidateRetrievalEngine.genreComponents($0)
                        .isDisjoint(with: CandidateRetrievalEngine.genreComponents(item.genreKey))
                }) else { continue }
                guard ContextualIntelligenceSystem.allows(item, in: request.context) else { continue }
                guard !negatives.isPermanentRejection(item, profile: profile, now: now) else { continue }
                seen.insert(item.id)
                results.append(RecommendationCandidate(item: item, sources: [entry.source]))
                if results.count >= limit { return results }
            }
        }
        return results
    }
}
