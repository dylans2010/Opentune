import CNativeRecommendations
import Foundation

// Native Taste recommendations: the Swift wrapper around the native C/C++
// scoring core (`CNativeRecommendations`, pure C — see its header for the
// algorithm and weights).
//
// LOCAL ONLY: all user data stays on this device and is never sent anywhere.
// The engine receives only the sanitized `RecommendationContext` (seed song,
// playlist songs, excluded ids). Taste is built locally inside this call
// from `LibraryStore` (`RecommendationEngine.buildTasteProfile` — the same
// pattern as the other engines, never a rescan of raw history) and from
// `MusicMemoryStore.snapshot()` (the only learned-preference read path).
// The C function receives only plain numbers (affinities, scores, flags,
// durations, opaque artist grouping keys) — no titles, ids, or history —
// and performs no I/O and no networking. Catalog lookups use only the
// existing catalog paths with plain song/artist/genre strings, and every
// returned song came back from the catalogue through those paths.
//
// How ranking works:
// 1. Candidates are gathered from the catalog: radio after the seed plus
//    artist/genre searches steered by the local taste profile (or, with no
//    store, by the memory snapshot's ranked artists/genres).
// 2. Candidates are filtered through
//    `RecommendationEngine.filterNewRecommendations` when a store is
//    available (excludes owned, skipped, and duplicate tracks); without a
//    store the same duplicate-key rule is applied against the context.
// 3. Tracks with explicit negative feedback, and tracks by strongly
//    disliked artists, are dropped — the same guard `personalize` applies.
// 4. Per-candidate features are marshalled to the C scorer, which returns
//    ranked indices; those map back to songs, then the shared context
//    finalize step applies the seed/playlist/exclusion filter and the limit.
// 5. If the C call ever reports an error, the engine falls back to the
//    filtered candidates in catalog order — never a crash, never garbage.

public struct NativeTasteEngine: MusicRecommendationEngine {
    public var id: String { "native-taste" }
    public var displayName: String { "Native Taste" }

    private let catalog: any RecommendationCatalogSource
    private let libraryStore: LibraryStore?
    private let memoryOverride: MusicMemorySnapshot?
    private let fixedNow: Date?

    public init(
        catalog: any RecommendationCatalogSource = InnertubeRecommendationSource(),
        libraryStore: LibraryStore? = nil,
        memory: MusicMemorySnapshot? = nil,
        now: Date? = nil
    ) {
        self.catalog = catalog
        self.libraryStore = libraryStore
        self.memoryOverride = memory
        self.fixedNow = now
    }

    public func recommend(context: RecommendationContext, limit: Int) async throws -> [Song] {
        RecommendationPrivacy.assertLocalOnly(context: context)
        try Task.checkCancellation()
        guard limit > 0 else { return [] }
        let now = fixedNow ?? Date()
        let memory: MusicMemorySnapshot
        if let memoryOverride {
            memory = memoryOverride
        } else {
            memory = await MusicMemoryStore.shared.snapshot()
        }

        let profile = libraryStore.map { RecommendationEngine.buildTasteProfile(from: $0, now: now) }
        let candidates = await gatherCandidates(context: context, profile: profile, memory: memory)
        try Task.checkCancellation()
        guard !candidates.isEmpty else { return [] }

        let fresh: [Song]
        if let profile {
            fresh = RecommendationEngine.filterNewRecommendations(candidates, excluding: profile)
        } else {
            fresh = deduplicated(candidates, excluding: context)
        }
        let rankable = rankableCandidates(fresh, memory: memory)
        guard !rankable.isEmpty else { return [] }

        let likedIds = Set((libraryStore?.liked ?? []).map(\.videoId))
        let downloadedIds = Set((libraryStore?.downloads ?? []).map(\.song.videoId))
        let (features, seedFeatures) = candidateFeatures(
            for: rankable, seed: context.seedSong, memory: memory, profile: profile,
            likedIds: likedIds, downloadedIds: downloadedIds, now: now
        )
        let ranked = rankSongs(rankable, features: features, seed: seedFeatures)
        return RecommendationEngineSupport.finalize(ranked, context: context, limit: limit)
    }

    // MARK: - Candidate gathering

    private func gatherCandidates(
        context: RecommendationContext, profile: ListeningTasteProfile?, memory: MusicMemorySnapshot
    ) async -> [Song] {
        let seed = context.seedSong
        var queries: [String] = []
        let seedArtist = seed.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !seedArtist.isEmpty {
            queries.append("\(seedArtist) songs")
        }
        let topArtist = profile?.topArtists.first?.artist ?? memory.topArtists(limit: 1).first
        if let topArtist, !topArtist.isEmpty, topArtist != seedArtist {
            queries.append("\(topArtist) similar artists")
        }
        let seedGenre = seed.genre?.trimmingCharacters(in: .whitespacesAndNewlines)
        let topGenre = profile?.topGenres.first?.genre ?? memory.topGenres(limit: 1).first
        if let topGenre, !topGenre.isEmpty, topGenre != seedGenre {
            queries.append("\(topGenre) essentials")
        }
        let uniqueQueries = Array(NSOrderedSet(array: queries).array.compactMap { $0 as? String }.prefix(3))

        // Fetches run concurrently, but results merge in a fixed order
        // (radio first, then searches in query order) so the candidate list
        // — and therefore the ranking — does not depend on network timing.
        enum FetchResult: Sendable {
            case radio([Song])
            case query(Int, [Song])
        }
        var radioSongs: [Song] = []
        var querySongs: [[Song]] = Array(repeating: [], count: uniqueQueries.count)
        await withTaskGroup(of: FetchResult.self) { group in
            group.addTask {
                .radio((try? await self.catalog.radio(after: seed)) ?? [])
            }
            for (index, query) in uniqueQueries.enumerated() {
                group.addTask {
                    .query(index, (try? await self.catalog.searchSongs(query)) ?? [])
                }
            }
            for await result in group {
                switch result {
                case let .radio(songs):
                    radioSongs = songs
                case let .query(index, songs):
                    querySongs[index] = songs
                }
            }
        }
        return radioSongs + querySongs.flatMap { $0 }
    }

    // MARK: - Filtering

    // The no-store equivalent of `filterNewRecommendations`: drops empty /
    // local / excluded tracks and collapses duplicate recordings (same
    // title + artist) while keeping the first occurrence.
    private func deduplicated(_ candidates: [Song], excluding context: RecommendationContext) -> [Song] {
        var excluded = context.excludedVideoIds
        excluded.insert(context.seedSong.videoId)
        for song in context.playlistSongs {
            excluded.insert(song.videoId)
        }
        var seenIds = Set<String>()
        var seenKeys = Set<String>()
        var result: [Song] = []
        for song in candidates {
            guard !song.videoId.isEmpty, !song.isLocalTrack else { continue }
            guard !excluded.contains(song.videoId) else { continue }
            guard seenIds.insert(song.videoId).inserted else { continue }
            let dupKey = LibraryDuplicates.key(for: song)
            if !dupKey.hasSuffix("\u{1F}") {
                guard seenKeys.insert(dupKey).inserted else { continue }
            }
            result.append(song)
        }
        return result
    }

    // Mirrors the guard in `RecommendationEngine.personalize`: explicit
    // negative feedback and strongly disliked artists are dropped outright;
    // graded skip rates stay in and are handled by the C skip penalty.
    private func rankableCandidates(_ songs: [Song], memory: MusicMemorySnapshot) -> [Song] {
        guard memory.isEnabled else { return songs }
        return songs.filter { song in
            if let track = memory.tracks[song.videoId], track.feedback < 0 { return false }
            if (memory.artistAffinity[MusicMemorySnapshot.artistKey(for: song)] ?? 0) <= -0.6 { return false }
            return true
        }
    }

    // MARK: - Feature marshalling

    // Builds one feature row per candidate plus the seed features, all
    // clamped into the ranges the C scorer validates. Affinities come from
    // the memory snapshot first (already decayed, in [-1, 1]); the taste
    // profile's integer top-artist/genre scores are the fallback, normalized
    // by the top score. Artist grouping keys are assigned incrementing ids
    // in first-seen order — stable within the call, which is all the C
    // diversity penalty needs.
    private func candidateFeatures(
        for songs: [Song], seed: Song, memory: MusicMemorySnapshot, profile: ListeningTasteProfile?,
        likedIds: Set<String>, downloadedIds: Set<String>, now: Date
    ) -> (features: [CNativeCandidateFeatures], seedFeatures: CNativeSeedFeatures) {
        let profileArtistAffinity = normalizedAffinities(profile?.topArtists.map { (name: $0.artist, score: $0.score) } ?? [])
        let profileGenreAffinity = normalizedAffinities(profile?.topGenres.map { (name: $0.genre, score: $0.count) } ?? [])
        let seedArtistKey = MusicMemorySnapshot.artistKey(for: seed)
        let seedGenreKey = seed.genre.map(MusicMemorySnapshot.key)

        func artistAffinity(for song: Song) -> Double {
            let key = MusicMemorySnapshot.artistKey(for: song)
            if let affinity = memory.artistAffinity[key] { return clamp(affinity, low: -1, high: 1) }
            return profileArtistAffinity[key] ?? 0
        }

        func genreAffinity(for song: Song) -> Double {
            guard let genre = song.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty else { return 0 }
            let key = MusicMemorySnapshot.key(genre)
            if let affinity = memory.genreAffinity[key] { return clamp(affinity, low: -1, high: 1) }
            return profileGenreAffinity[key] ?? 0
        }

        var artistIds: [String: Int64] = [:]
        var nextArtistId: Int64 = 0
        func artistId(for song: Song) -> Int64 {
            let key = MusicMemorySnapshot.artistKey(for: song)
            if let existing = artistIds[key] { return existing }
            let assigned = nextArtistId
            nextArtistId += 1
            artistIds[key] = assigned
            return assigned
        }

        func features(for song: Song) -> CNativeCandidateFeatures {
            var row = CNativeCandidateFeatures()
            let track = memory.tracks[song.videoId]
            row.artist_affinity = artistAffinity(for: song)
            row.genre_affinity = genreAffinity(for: song)
            if let track {
                let age = max(0, now.timeIntervalSince(max(track.lastPlayedAt, track.lastSkippedAt ?? .distantPast)))
                row.recency_score = pow(0.5, age / MusicMemorySnapshot.trackHalfLife)
                row.play_score = min(1, log1p(Double(max(0, track.plays))) / log1p(10))
                let total = track.plays + track.skips
                row.skip_penalty = total > 0 ? Double(max(0, track.skips)) / Double(total) : 0
            }
            row.liked = (track?.isLiked == true || likedIds.contains(song.videoId)) ? 1 : 0
            row.downloaded = downloadedIds.contains(song.videoId) ? 1 : 0
            row.duration_seconds = max(0, Double(song.durationMs) / 1_000)
            row.seed_artist_match = MusicMemorySnapshot.artistKey(for: song) == seedArtistKey ? 1 : 0
            if let seedGenreKey, let genre = song.genre?.trimmingCharacters(in: .whitespacesAndNewlines),
               !genre.isEmpty, MusicMemorySnapshot.key(genre) == seedGenreKey {
                row.seed_genre_match = 1
            }
            row.artist_id = artistId(for: song)
            return row
        }

        var seedFeatures = CNativeSeedFeatures()
        seedFeatures.artist_affinity = artistAffinity(for: seed)
        seedFeatures.genre_affinity = genreAffinity(for: seed)
        seedFeatures.duration_seconds = max(0, Double(seed.durationMs) / 1_000)
        let seedTrack = memory.tracks[seed.videoId]
        seedFeatures.liked = (seedTrack?.isLiked == true || likedIds.contains(seed.videoId)) ? 1 : 0

        return (songs.map(features(for:)), seedFeatures)
    }

    private func normalizedAffinities(_ ranked: [(name: String, score: Int)]) -> [String: Double] {
        guard let top = ranked.map({ $0.score }).max(), top > 0 else { return [:] }
        var result: [String: Double] = [:]
        for entry in ranked {
            result[MusicMemorySnapshot.key(entry.name)] = clamp(Double(entry.score) / Double(top), low: -1, high: 1)
        }
        return result
    }

    private func clamp(_ value: Double, low: Double, high: Double) -> Double {
        min(high, max(low, value))
    }

    // MARK: - C ranking

    // Calls the C scorer and maps its ranked indices back to songs. The C
    // call is total: it validates every input and reports an error code
    // instead of crashing or returning garbage. On any error — or on an
    // out-of-range index, which the C contract forbids — the input order is
    // returned unchanged so the caller still gets real catalog songs.
    private func rankSongs(
        _ songs: [Song], features: [CNativeCandidateFeatures], seed: CNativeSeedFeatures
    ) -> [Song] {
        guard !songs.isEmpty, features.count == songs.count else { return songs }
        var rankedIndices = [Int32](repeating: 0, count: songs.count)
        let status = features.withUnsafeBufferPointer { featurePointer in
            rankedIndices.withUnsafeMutableBufferPointer { rankedPointer in
                var seedFeatures = seed
                return cnative_rank_candidates(
                    featurePointer.baseAddress, songs.count, &seedFeatures, nil, nil,
                    rankedPointer.baseAddress, songs.count
                )
            }
        }
        guard status == CNATIVE_OK else { return songs }
        var ranked: [Song] = []
        ranked.reserveCapacity(songs.count)
        for index in rankedIndices {
            guard index >= 0, index < songs.count else { return songs }
            ranked.append(songs[Int(index)])
        }
        guard Set(rankedIndices).count == songs.count else { return songs }
        return ranked
    }
}
