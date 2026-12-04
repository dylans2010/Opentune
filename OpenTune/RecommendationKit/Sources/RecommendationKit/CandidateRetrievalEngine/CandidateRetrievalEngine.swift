import Foundation

/// Where a candidate came from. Retrieval keeps the provenance so an
/// explanation can name a real source instead of inventing one.
public enum CandidateSource: String, Hashable, Sendable, CaseIterable {
    case library
    case relatedToSeed
    case relatedToArtist
    case relatedToGenre
    case searchArtist
    case searchGenre
    case popular
    case rediscovery
    case sequence
}

public struct RecommendationCandidate: Hashable, Sendable {
    public var item: MusicItem
    public var sources: Set<CandidateSource>

    public init(item: MusicItem, sources: Set<CandidateSource>) {
        self.item = item
        self.sources = sources
    }
}

/// Retrieves candidate tracks from the application's catalog provider.
/// It never scans an entire remote catalog: every call is bounded, the
/// provider is asked for a handful of related/searched lists, and the
/// result set is capped before scoring.
public struct CandidateRetrievalEngine: Sendable {
    public struct Configuration: Sendable, Hashable {
        public var maximumCandidates: Int
        public var libraryLimit: Int
        public var relatedLimit: Int
        public var searchLimit: Int
        public var artistSeedLimit: Int
        public var genreSeedLimit: Int

        public init(
            maximumCandidates: Int = 400,
            libraryLimit: Int = 120,
            relatedLimit: Int = 40,
            searchLimit: Int = 30,
            artistSeedLimit: Int = 3,
            genreSeedLimit: Int = 2
        ) {
            self.maximumCandidates = max(1, maximumCandidates)
            self.libraryLimit = max(1, libraryLimit)
            self.relatedLimit = max(1, relatedLimit)
            self.searchLimit = max(1, searchLimit)
            self.artistSeedLimit = max(0, artistSeedLimit)
            self.genreSeedLimit = max(0, genreSeedLimit)
        }

        public static let standard = Configuration()
    }

    public var configuration: Configuration

    public init(configuration: Configuration = .standard) {
        self.configuration = configuration
    }

    /// Gathers candidates concurrently from bounded sources. Empty
    /// provider results are simply absent: nothing is synthesized.
    public func candidates(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        catalog: any RecommendationCatalog,
        now: Date = Date()
    ) async -> [RecommendationCandidate] {
        let objective = request.policy.objective
        let seed = request.seedItem
        let artists = ArtistIntelligenceSystem.seedArtists(profile: profile, now: now, limit: configuration.artistSeedLimit)
        let genres = GenreIntelligenceSystem.topGenres(profile: profile, now: now, limit: configuration.genreSeedLimit)
        let offlineOnly = request.context.isOffline || request.policy.requiresDownloaded

        var collected: [(source: CandidateSource, items: [MusicItem])] = []
        collected.reserveCapacity(8)

        let library = await catalog.libraryItems(limit: configuration.libraryLimit)
        collected.append((.library, library))

        if let seed {
            let related = await catalog.relatedItems(to: seed, limit: configuration.relatedLimit)
            collected.append((.relatedToSeed, related))
            for artist in artists.prefix(2) {
                let relatedToArtist = await catalog.searchItems(
                    matching: "\(artist.displayName) radio",
                    limit: configuration.searchLimit
                )
                collected.append((.relatedToArtist, relatedToArtist))
            }
        } else {
            for artist in artists {
                let related = await catalog.searchItems(
                    matching: "\(artist.displayName) similar artists",
                    limit: configuration.searchLimit
                )
                collected.append((.relatedToArtist, related))
            }
        }

        for genre in genres where !genre.key.isEmpty {
            let searched = await catalog.searchItems(
                matching: "\(genre.key) essentials",
                limit: configuration.searchLimit
            )
            collected.append((.searchGenre, searched))
        }

        if profile.isEmpty || objective == .rediscovery || objective == .quickPicks {
            let popular = await catalog.popularItems(limit: configuration.searchLimit * 2)
            collected.append((.popular, popular))
        }

        return merge(
            collected,
            excluding: request.excludedItemIDs,
            offlineOnly: offlineOnly
        )
    }

    /// Interleaves sources round-robin, dedupes by catalog id, drops
    /// non-track entities and caps the total.
    private func merge(
        _ collected: [(source: CandidateSource, items: [MusicItem])],
        excluding: Set<String>,
        offlineOnly: Bool
    ) -> [RecommendationCandidate] {
        var byID: [String: RecommendationCandidate] = [:]
        var order: [String] = []
        let maxCount = collected.map { $0.items.count }.max() ?? 0
        for position in 0..<maxCount {
            for entry in collected where position < entry.items.count {
                let item = entry.items[position]
                guard item.isTrack, !item.id.isEmpty, !excluding.contains(item.id) else { continue }
                if offlineOnly && !item.isDownloaded { continue }
                if var existing = byID[item.id] {
                    existing.sources.insert(entry.source)
                    byID[item.id] = existing
                } else {
                    byID[item.id] = RecommendationCandidate(item: item, sources: [entry.source])
                    order.append(item.id)
                    if order.count >= configuration.maximumCandidates { return order.compactMap { byID[$0] } }
                }
            }
        }
        return order.compactMap { byID[$0] }
    }
}
