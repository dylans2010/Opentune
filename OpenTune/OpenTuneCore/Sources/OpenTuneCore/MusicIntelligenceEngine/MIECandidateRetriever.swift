import Foundation

/// Multi-stage candidate retrieval: library pool, catalogue queries derived
/// from the resolved intent, radio seeds around similarity references, and
/// targeted replenishment when the verified pool falls short. Retrieval is
/// adaptive but bounded — it never fabricates candidates.
public struct MIECandidateRetriever: Sendable {
    public var environment: MIEEnvironment
    public var intent: MIEGenerationIntent
    public var context: MIEListeningContext
    public var resolvedArtists: [String: MIEResolvedArtist]
    public var similaritySeeds: [Song]

    public init(
        environment: MIEEnvironment,
        intent: MIEGenerationIntent,
        context: MIEListeningContext,
        resolvedArtists: [String: MIEResolvedArtist] = [:],
        similaritySeeds: [Song] = []
    ) {
        self.environment = environment
        self.intent = intent
        self.context = context
        self.resolvedArtists = resolvedArtists
        self.similaritySeeds = similaritySeeds
    }

    /// A retrieved, not-yet-validated pool with provenance.
    public struct Pool: Sendable {
        public var songs: [Song]
        public var queriesUsed: [String]
        public var libraryCount: Int
        public var catalogCount: Int
    }

    /// Retrieves the raw candidate pool.
    /// - Parameters:
    ///   - targetCount: how many verified tracks are wanted (drives rounds).
    ///   - progress: stage callback.
    public func retrieve(targetCount: Int, maxRounds: Int, progress: (@Sendable (MIEStage) -> Void)? = nil) async -> Pool {
        var allSongs: [Song] = []
        var seen = Set<String>()
        var queriesUsed: [String] = []
        var libraryCount = 0
        var catalogCount = 0

        func add(_ songs: [Song]) {
            for song in songs {
                let key = song.videoId.isEmpty ? "\(song.title)|\(song.artist)" : song.videoId
                if seen.insert(key).inserted { allSongs.append(song) }
            }
        }

        // Stage 1: library candidates.
        if intent.scope != .catalogOnly {
            progress?( .retrievingLibrary)
            let librarySongs = libraryCandidates()
            libraryCount = librarySongs.count
            add(librarySongs)
        }

        // Stage 2+: catalogue queries, adaptive rounds.
        progress?( .retrievingCatalog)
        var queries = catalogQueries()
        var round = 0
        var lastCount = 0
        while round < max(1, maxRounds), !queries.isEmpty {
            round += 1
            let batch = Array(queries.prefix(6))
            queries.removeFirst(min(6, queries.count))
            queriesUsed.append(contentsOf: batch)
            let fetched = await fetchCatalog(batch)
            let before = allSongs.count
            add(fetched)
            catalogCount += allSongs.count - before
            // Stop early once the pool is comfortably larger than needed.
            if allSongs.count >= targetCount * 4 + 40 { break }
            if allSongs.count == lastCount, round >= 2 { break }
            lastCount = allSongs.count
        }

        // Radio seeds around similarity references and top seeds.
        if !similaritySeeds.isEmpty, allSongs.count < targetCount * 3 {
            progress?( .retrievingCatalog)
            let radioSongs = await fetchRadio(seeds: Array(similaritySeeds.prefix(3)))
            add(radioSongs)
            catalogCount += radioSongs.count
        }

        return Pool(songs: allSongs, queriesUsed: queriesUsed, libraryCount: libraryCount, catalogCount: catalogCount)
    }

    // MARK: - Library pool

    private func libraryCandidates() -> [Song] {
        let store = environment.store
        let all = store.allLibrarySongs()
        guard !all.isEmpty else { return [] }
        var candidates: [Song] = []
        var seen = Set<String>()

        func add(_ songs: [Song]) {
            for song in songs where seen.insert(song.videoId).inserted {
                candidates.append(song)
            }
        }

        // Artist-constrained library search.
        let artistNames = intent.artistRequirements.map(\.name) + intent.excludedArtistNames
        for name in artistNames where !name.isEmpty {
            add(FuzzyMatcher.rank(all, query: name) { [$0.artist, $0.title] })
        }
        // Credits-aware artist matching (featured artists included).
        for song in all {
            let analysis = MIENameMatcher.analyze(song)
            let required = intent.artistRequirements.contains { req in
                MIENameMatcher.position(of: req.name, in: analysis) != nil
            }
            if required, seen.insert(song.videoId).inserted { candidates.append(song) }
        }

        // Played-state requirements.
        let playedIds = Set(store.history.map(\.song.videoId))
        if intent.unplayedOnly {
            add(all.filter { store.playCount(for: $0.videoId) == 0 && !playedIds.contains($0.videoId) })
        }
        if intent.playedOnly {
            add(all.filter { playedIds.contains($0.videoId) })
        }

        // Prompt text search.
        if !intent.rawPrompt.isEmpty {
            add(LibraryIntelligence.search(intent.rawPrompt, in: store, now: environment.now()).matchedSongs)
        }
        for mood in intent.moods {
            add(all.filter { MIESemanticAnalyzer.songMatchesMood($0, mood: mood) })
        }
        for genre in intent.genres {
            add(all.filter { MIESemanticAnalyzer.songMatchesGenre($0, genre: genre) })
        }
        if let minYear = intent.minYear, let maxYear = intent.maxYear {
            add(all.filter { song in song.releaseYear.map { (minYear...maxYear).contains($0) } ?? false })
        }

        // Fallback: when nothing else matched and there are no hard artist
        // constraints, offer the most-played library songs as the pool.
        if candidates.isEmpty, !intent.hasHardConstraints {
            add(all.sorted { store.playCount(for: $0.videoId) > store.playCount(for: $1.videoId) })
        }
        return candidates
    }

    // MARK: - Catalogue queries

    /// Builds optimized catalog queries from the resolved intent.
    public func catalogQueries() -> [String] {
        var queries: [String] = []
        func add(_ q: String) {
            let trimmed = q.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !queries.contains(trimmed) else { return }
            queries.append(trimmed)
        }

        let profile = RecommendationEngine.buildTasteProfile(from: environment.store, now: environment.now())

        // Artist-discography queries — highest priority for artist requests.
        for requirement in intent.artistRequirements where requirement.mode != .similarToArtist && requirement.mode != .inspiredByArtist {
            let name = resolvedArtists[requirement.name]?.name ?? requirement.name
            switch requirement.mode {
            case .featuredArtistOnly:
                add("\(name) featured songs")
                add("songs featuring \(name)")
            case .soloArtistOnly, .primaryArtistOnly:
                add("\(name) songs")
                add("\(name) hits")
            case .collaboratorDiscovery:
                add("\(name) collaborations")
                add("\(name) songs featuring")
            case .anyRequestedArtist, .allRequestedArtists:
                add("\(name) songs")
            default:
                add("\(name) songs")
                add("\(name) hits")
                add("best of \(name)")
            }
            if let partner = requirement.featuredPartner {
                add("\(name) \(partner)")
                add("\(name) featuring \(partner)")
            }
        }
        for excluded in intent.excludedArtistNames.prefix(2) {
            _ = excluded // exclusions shape validation, not queries
        }

        // Similarity references.
        for reference in intent.similarityReferences {
            add("\(reference) songs")
            add("songs like \(reference)")
        }
        if let seedTitle = intent.seedSongTitle {
            add("\(seedTitle) similar songs")
        }

        // Mood/genre/activity queries.
        let moodText = intent.moods.joined(separator: " ")
        let genreText = intent.genres.joined(separator: " ")
        let activityText = intent.activities.joined(separator: " ")
        let descriptorText = intent.descriptors.prefix(4).joined(separator: " ")
        let base = [moodText, genreText, activityText, descriptorText]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if !base.isEmpty {
            add("\(base) songs")
            add("\(base) music")
            add("best \(base)")
        }
        if !intent.languages.isEmpty {
            add("\(intent.languages.joined(separator: " ")) music")
        }
        if intent.instrumentalOnly {
            add("instrumental \(genreText)".trimmingCharacters(in: .whitespaces) + " music")
        }

        // Taste-profile broadening for non-artist requests.
        if intent.artistRequirements.isEmpty {
            if let topArtist = profile.topArtists.first?.artist {
                add("\(base) \(topArtist)".trimmingCharacters(in: .whitespaces) + " songs")
            }
            if let topGenre = profile.topGenres.first?.genre {
                add("\(topGenre) \(moodText)".trimmingCharacters(in: .whitespaces) + " songs")
            }
        }
        return queries
    }

    // MARK: - Fetching

    private func fetchCatalog(_ queries: [String]) async -> [Song] {
        await withTaskGroup(of: [Song].self) { group in
            for query in queries {
                group.addTask { [source = environment.source] in
                    (try? await source.searchSongCatalog(query)) ?? []
                }
            }
            var merged: [Song] = []
            var seen = Set<String>()
            for await songs in group {
                for song in songs where seen.insert(song.videoId).inserted {
                    merged.append(song)
                }
            }
            return merged
        }
    }

    private func fetchRadio(seeds: [Song]) async -> [Song] {
        await withTaskGroup(of: [Song].self) { group in
            for seed in seeds {
                group.addTask { [source = environment.source] in
                    (try? await source.radio(after: seed)) ?? []
                }
            }
            var merged: [Song] = []
            var seen = Set<String>()
            for await songs in group {
                for song in songs where seen.insert(song.videoId).inserted {
                    merged.append(song)
                }
            }
            return merged
        }
    }
}
