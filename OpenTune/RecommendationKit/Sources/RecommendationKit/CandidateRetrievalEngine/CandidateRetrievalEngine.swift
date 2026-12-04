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
    case coOccurrence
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
/// result set is capped before scoring. All provider calls run
/// concurrently, and the configured exploration share is filled with the
/// best unfamiliar candidates the catalog actually returned.
public struct CandidateRetrievalEngine: Sendable {
    public struct Configuration: Sendable, Hashable {
        public var maximumCandidates: Int
        public var libraryLimit: Int
        public var relatedLimit: Int
        public var searchLimit: Int
        public var artistSeedLimit: Int
        public var genreSeedLimit: Int
        public var sequenceLimit: Int
        public var coOccurrenceLimit: Int

        public init(
            maximumCandidates: Int = 400,
            libraryLimit: Int = 120,
            relatedLimit: Int = 40,
            searchLimit: Int = 30,
            artistSeedLimit: Int = 3,
            genreSeedLimit: Int = 2,
            sequenceLimit: Int = 20,
            coOccurrenceLimit: Int = 20
        ) {
            self.maximumCandidates = max(1, maximumCandidates)
            self.libraryLimit = max(1, libraryLimit)
            self.relatedLimit = max(1, relatedLimit)
            self.searchLimit = max(1, searchLimit)
            self.artistSeedLimit = max(0, artistSeedLimit)
            self.genreSeedLimit = max(0, genreSeedLimit)
            self.sequenceLimit = max(0, sequenceLimit)
            self.coOccurrenceLimit = max(0, coOccurrenceLimit)
        }

        public static let standard = Configuration()
    }

    public var configuration: Configuration

    public init(configuration: Configuration = .standard) {
        self.configuration = configuration
    }

    /// Gathers candidates from the bounded sources concurrently and
    /// assembles them in a fixed source order, so concurrency never
    /// changes the result order.
    public func candidates(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        catalog: any RecommendationCatalog,
        now: Date = Date()
    ) async -> [RecommendationCandidate] {
        await retrieve(
            for: request,
            profile: profile,
            catalog: catalog,
            sequencer: nil,
            graph: nil,
            now: now
        )
    }

    /// Same retrieval, plus the sequence prediction engine as a real
    /// candidate source. The sequencer only proposes ids; every item is
    /// resolved through the catalog, so a missing entity is dropped, not
    /// invented.
    public func candidates(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        catalog: any RecommendationCatalog,
        sequencer: MusicSequencePredictionEngine,
        graph: MusicRelationshipGraph? = nil,
        now: Date = Date()
    ) async -> [RecommendationCandidate] {
        await retrieve(
            for: request,
            profile: profile,
            catalog: catalog,
            sequencer: sequencer,
            graph: graph,
            now: now
        )
    }

    /// Splits a catalog genre key into normalised components, so a value
    /// like "Rock, Pop" never matches or misses as a single opaque key.
    public static func genreComponents(_ genreKey: String) -> Set<String> {
        let separators = CharacterSet(charactersIn: ",/;&|+")
        let parts = genreKey
            .lowercased()
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Set(parts.isEmpty ? [genreKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] : parts)
            .subtracting([""])
    }

    private enum Job: Sendable {
        case library(limit: Int)
        case popular(limit: Int)
        case related(to: MusicItem, limit: Int)
        case search(source: CandidateSource, query: String, limit: Int)
        case sequence(ids: [String])
        case coOccurrence(ids: [String])

        var source: CandidateSource {
            switch self {
            case .library: return .library
            case .popular: return .popular
            case .related: return .relatedToSeed
            case let .search(source, _, _): return source
            case .sequence: return .sequence
            case .coOccurrence: return .coOccurrence
            }
        }
    }

    private func retrieve(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        catalog: any RecommendationCatalog,
        sequencer: MusicSequencePredictionEngine?,
        graph: MusicRelationshipGraph?,
        now: Date
    ) async -> [RecommendationCandidate] {
        let objective = request.policy.objective
        let seed = request.seedItem
        let artists = ArtistIntelligenceSystem.seedArtists(
            profile: profile,
            now: now,
            limit: configuration.artistSeedLimit
        )
        let genres = GenreIntelligenceSystem.topGenres(
            profile: profile,
            now: now,
            limit: configuration.genreSeedLimit
        )
        let offlineOnly = request.context.isOffline || request.policy.requiresDownloaded

        var jobs: [Job] = []
        jobs.append(.library(limit: configuration.libraryLimit))
        if let seed {
            jobs.append(.related(to: seed, limit: configuration.relatedLimit))
            for artist in artists.prefix(2) where !artist.displayName.isEmpty {
                jobs.append(.search(
                    source: .relatedToArtist,
                    query: "\(artist.displayName) radio",
                    limit: configuration.searchLimit
                ))
            }
        } else {
            for artist in artists where !artist.displayName.isEmpty {
                jobs.append(.search(
                    source: .relatedToArtist,
                    query: "\(artist.displayName) similar artists",
                    limit: configuration.searchLimit
                ))
            }
        }
        for genre in genres {
            let components = Self.genreComponents(genre.key)
            guard let name = components.sorted().first, !name.isEmpty else { continue }
            jobs.append(.search(
                source: .searchGenre,
                query: "\(name) essentials",
                limit: configuration.searchLimit
            ))
        }
        if profile.isEmpty || objective == .rediscovery || objective == .quickPicks {
            jobs.append(.popular(limit: configuration.searchLimit * 2))
        }
        if let sequencer, let seed, configuration.sequenceLimit > 0 {
            let successors = await sequencer.successors(of: seed, limit: configuration.sequenceLimit)
            if !successors.isEmpty {
                jobs.append(.sequence(ids: successors.map(\.trackID)))
            }
        }
        // Relationship-graph source: tracks the user really continued
        // playing after the seed (or a freshly played track). Ids only
        // propose; every item is resolved through the catalog below, so
        // a pruned or deleted track contributes nothing rather than an
        // invented candidate.
        if let graph, configuration.coOccurrenceLimit > 0 {
            var keys: [String] = []
            if let seed { keys.append(seed.id) }
            keys.append(contentsOf: profile.recentTrackIDs.prefix(3))
            var ids: [String] = []
            for key in Set(keys) {
                for edge in await graph.edges(
                    from: key,
                    kind: .userCoOccurrence,
                    limit: configuration.coOccurrenceLimit
                ) {
                    ids.append(edge.target)
                }
            }
            if !ids.isEmpty {
                jobs.append(.coOccurrence(ids: ids))
            }
        }

        var slots = [(source: CandidateSource, items: [MusicItem])?](
            repeating: nil,
            count: jobs.count
        )
        await withTaskGroup(of: (index: Int, source: CandidateSource, items: [MusicItem]).self) { group in
            for (index, job) in jobs.enumerated() {
                group.addTask {
                    (index, job.source, await Self.resolve(job, catalog: catalog))
                }
            }
            for await result in group {
                slots[result.index] = (result.source, result.items)
            }
        }
        let collected = slots.compactMap { $0 }

        let rate = AffinityMath.clamp(request.policy.explorationRate, 0, 1)
        let quota = RecommendationScoringEngine.explorationQuota(
            limit: configuration.maximumCandidates,
            rate: rate
        )
        return merge(
            collected,
            excluding: request.excludedItemIDs,
            offlineOnly: offlineOnly,
            playCounts: profile.playCounts,
            explorationQuota: quota
        )
    }

    private static func resolve(_ job: Job, catalog: any RecommendationCatalog) async -> [MusicItem] {
        switch job {
        case let .library(limit):
            return await catalog.libraryItems(limit: limit)
        case let .popular(limit):
            return await catalog.popularItems(limit: limit)
        case let .related(item, limit):
            return await catalog.relatedItems(to: item, limit: limit)
        case let .search(_, query, limit):
            return await catalog.searchItems(matching: query, limit: limit)
        case let .sequence(ids):
            var items: [MusicItem] = []
            for id in ids {
                if let item = await catalog.item(id: id) { items.append(item) }
            }
            return items
        case let .coOccurrence(ids):
            var items: [MusicItem] = []
            for id in ids {
                if let item = await catalog.item(id: id) { items.append(item) }
            }
            return items
        }
    }

    /// Interleaves sources round-robin, dedupes by catalog id, drops
    /// non-track entities and caps the total. When an exploration quota
    /// is requested, the best unfamiliar candidates outside the cap
    /// replace the lowest-ranked familiar ones, so the requested share of
    /// unfamiliar music is real (never invented when the catalog has
    /// none to offer).
    private func merge(
        _ collected: [(source: CandidateSource, items: [MusicItem])],
        excluding: Set<String>,
        offlineOnly: Bool,
        playCounts: [String: Int],
        explorationQuota: Int
    ) -> [RecommendationCandidate] {
        var byID: [String: RecommendationCandidate] = [:]
        var order: [String] = []
        let reserve = min(64, max(0, explorationQuota))
        let cap = configuration.maximumCandidates + reserve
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
                    if order.count >= cap {
                        return select(
                            order.compactMap { byID[$0] },
                            playCounts: playCounts,
                            explorationQuota: explorationQuota
                        )
                    }
                }
            }
        }
        return select(
            order.compactMap { byID[$0] },
            playCounts: playCounts,
            explorationQuota: explorationQuota
        )
    }

    private func select(
        _ ordered: [RecommendationCandidate],
        playCounts: [String: Int],
        explorationQuota: Int
    ) -> [RecommendationCandidate] {
        let limit = min(configuration.maximumCandidates, ordered.count)
        guard limit > 0 else { return [] }
        func unfamiliar(_ candidate: RecommendationCandidate) -> Bool {
            playCounts[candidate.item.id, default: 0] == 0 && !candidate.item.isLiked
        }
        var selected = Array(ordered.prefix(limit))
        guard explorationQuota > 0 else { return selected }
        var exploratory = selected.filter(unfamiliar).count
        guard exploratory < explorationQuota else { return selected }
        var outside = ordered.dropFirst(limit).filter(unfamiliar)
        while exploratory < explorationQuota, !outside.isEmpty {
            let candidate = outside.removeFirst()
            guard let replacement = selected.lastIndex(where: { !unfamiliar($0) }) else { break }
            selected[replacement] = candidate
            exploratory += 1
        }
        return selected
    }
}
