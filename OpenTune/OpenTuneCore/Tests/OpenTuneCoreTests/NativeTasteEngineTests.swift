import CNativeRecommendations
import Foundation
import Testing
@testable import OpenTuneCore

// Tests for the native C/C++ recommendation engine (CNativeRecommendations)
// and its Swift wrapper (NativeTasteEngine). The C tests call the scorer
// directly; the wrapper tests drive recommend() with a fake catalog and an
// injected memory snapshot, so no network or real library is involved.

// MARK: - Helpers

private func nativeTasteSong(_ id: String, artist: String, genre: String? = nil) -> Song {
    Song(videoId: id, title: "Title \(id)", artist: artist, durationText: "3:30", genre: genre)
}

private func nativeCandidate(
    artistAffinity: Double = 0, genreAffinity: Double = 0, recency: Double = 0, play: Double = 0,
    skip: Double = 0, liked: Int32 = 0, downloaded: Int32 = 0, duration: Double = 200,
    seedArtistMatch: Int32 = 0, seedGenreMatch: Int32 = 0, artistId: Int64 = 0
) -> CNativeCandidateFeatures {
    var row = CNativeCandidateFeatures()
    row.artist_affinity = artistAffinity
    row.genre_affinity = genreAffinity
    row.recency_score = recency
    row.play_score = play
    row.skip_penalty = skip
    row.liked = liked
    row.downloaded = downloaded
    row.duration_seconds = duration
    row.seed_artist_match = seedArtistMatch
    row.seed_genre_match = seedGenreMatch
    row.artist_id = artistId
    return row
}

private func nativeSeed(artistAffinity: Double = 0, genreAffinity: Double = 0, duration: Double = 200, liked: Int32 = 0) -> CNativeSeedFeatures {
    var seed = CNativeSeedFeatures()
    seed.artist_affinity = artistAffinity
    seed.genre_affinity = genreAffinity
    seed.duration_seconds = duration
    seed.liked = liked
    return seed
}

private func nativeRank(_ features: [CNativeCandidateFeatures], seed: CNativeSeedFeatures) -> (status: CNativeRecommendationsStatus, ranked: [Int32], scores: [Double]) {
    var ranked = [Int32](repeating: -1, count: features.count)
    var scores = [Double](repeating: 0, count: features.count)
    let status = features.withUnsafeBufferPointer { featurePointer in
        ranked.withUnsafeMutableBufferPointer { rankedPointer in
            scores.withUnsafeMutableBufferPointer { scoresPointer in
                var seedFeatures = seed
                return cnative_rank_candidates(
                    featurePointer.baseAddress, features.count, &seedFeatures, nil,
                    scoresPointer.baseAddress, rankedPointer.baseAddress, features.count
                )
            }
        }
    }
    return (status, ranked, scores)
}

private actor NativeFakeCatalog: RecommendationCatalogSource {
    var radioSongs: [Song]
    var searchSongsByQuery: [String: [Song]]

    init(radioSongs: [Song], searchSongsByQuery: [String: [Song]] = [:]) {
        self.radioSongs = radioSongs
        self.searchSongsByQuery = searchSongsByQuery
    }

    func radio(after song: Song) async throws -> [Song] { radioSongs }

    func searchSongs(_ query: String) async throws -> [Song] { searchSongsByQuery[query] ?? [] }
}

private func nativeTasteMemory(now: Date) -> MusicMemorySnapshot {
    var memory = MusicMemorySnapshot()
    memory.artistAffinity[MusicMemorySnapshot.key("Same Artist")] = 0.5
    let likedTrack = TrackMemory(
        song: nativeTasteSong("liked", artist: "Same Artist"), plays: 5, completions: 5,
        firstPlayedAt: now.addingTimeInterval(-86_400), lastPlayedAt: now.addingTimeInterval(-3_600),
        isLiked: true
    )
    let skippedTrack = TrackMemory(
        song: nativeTasteSong("skipped", artist: "Same Artist"), plays: 1, skips: 4,
        firstPlayedAt: now.addingTimeInterval(-86_400), lastPlayedAt: now,
        isLiked: false
    )
    memory.tracks["liked"] = likedTrack
    memory.tracks["skipped"] = skippedTrack
    return memory
}

// MARK: - C scorer: ranking behaviour

@Test func cNativeRankingIsDeterministic() {
    let features = [
        nativeCandidate(artistAffinity: 0.8, artistId: 1),
        nativeCandidate(artistAffinity: 0.7, artistId: 2),
        nativeCandidate(artistAffinity: 0.7, artistId: 3),
        nativeCandidate(artistAffinity: 0.2, artistId: 4),
    ]
    let first = nativeRank(features, seed: nativeSeed())
    let second = nativeRank(features, seed: nativeSeed())
    #expect(first.status == CNATIVE_OK)
    #expect(first.ranked == second.ranked)
    #expect(first.scores == second.scores)
    #expect(first.ranked == [0, 1, 2, 3])
}

@Test func cNativeRankingOrdersLikedAboveSkipped() {
    let features = [
        nativeCandidate(artistAffinity: 0.8, liked: 1, artistId: 1, seedArtistMatch: 1),
        nativeCandidate(artistAffinity: 0.8, skip: 1.0, artistId: 2),
        nativeCandidate(artistAffinity: 0.7, artistId: 1),
        nativeCandidate(artistAffinity: 0.6, artistId: 3),
    ]
    let result = nativeRank(features, seed: nativeSeed(artistAffinity: 0.8))
    #expect(result.status == CNATIVE_OK)
    #expect(result.ranked.first == 0)
    #expect(result.ranked.last == 1)
}

@Test func cNativeDiversityPenaltyKeepsOneArtistFromDominating() {
    let features = [
        nativeCandidate(artistAffinity: 0.9, artistId: 1),
        nativeCandidate(artistAffinity: 0.85, artistId: 1),
        nativeCandidate(artistAffinity: 0.8, artistId: 1),
        nativeCandidate(artistAffinity: 0.7, artistId: 2),
    ]
    let result = nativeRank(features, seed: nativeSeed())
    #expect(result.status == CNATIVE_OK)
    #expect(result.ranked == [0, 3, 1, 2])
}

@Test func cNativeSingleCandidateScoreMatchesWeights() {
    let features = [nativeCandidate(artistAffinity: 0.8, genreAffinity: 0.4, liked: 1, seedArtistMatch: 1, artistId: 1)]
    let result = nativeRank(features, seed: nativeSeed(artistAffinity: 0.8))
    #expect(result.status == CNATIVE_OK)
    #expect(result.ranked == [0])
    // 0.50*0.8 + 0.25*0.4 + 0.20*1*(0.5 + 0.5*0.8) + 0.25 = 0.93.
    #expect(abs(result.scores[0] - 0.93) < 1e-9)
}

@Test func cNativeDefaultWeightsAreSane() {
    let weights = cnative_default_weights()
    #expect(weights.artist_affinity > weights.genre_affinity)
    #expect(weights.skip_penalty > weights.liked_boost)
    #expect(weights.artist_affinity >= 0 && weights.genre_affinity >= 0 && weights.recency >= 0)
    #expect(weights.play >= 0 && weights.consecutive_artist >= 0 && weights.repeat_artist >= 0)
}

// MARK: - C scorer: garbage inputs fail cleanly

@Test func cNativeRankingRejectsGarbageInputs() {
    let features = [nativeCandidate(artistAffinity: 0.5, artistId: 1)]
    var ranked = [Int32](repeating: -1, count: 1)
    var seed = nativeSeed()
    let nullFeatures = features.withUnsafeBufferPointer { _ in
        ranked.withUnsafeMutableBufferPointer { out in
            cnative_rank_candidates(nil, 1, &seed, nil, nil, out.baseAddress, 1)
        }
    }
    #expect(nullFeatures == CNATIVE_ERR_NULL_POINTER)
    let nullSeed = features.withUnsafeBufferPointer { ptr in
        ranked.withUnsafeMutableBufferPointer { out in
            cnative_rank_candidates(ptr.baseAddress, 1, nil, nil, nil, out.baseAddress, 1)
        }
    }
    #expect(nullSeed == CNATIVE_ERR_NULL_POINTER)
    let nullOutput = features.withUnsafeBufferPointer { ptr in
        cnative_rank_candidates(ptr.baseAddress, 1, &seed, nil, nil, nil, 1)
    }
    #expect(nullOutput == CNATIVE_ERR_NULL_POINTER)
    let empty = nativeRank([], seed: nativeSeed())
    #expect(empty.status == CNATIVE_ERR_EMPTY)
    let tooMany = features.withUnsafeBufferPointer { ptr in
        ranked.withUnsafeMutableBufferPointer { out in
            cnative_rank_candidates(ptr.baseAddress, Int(CNATIVE_MAX_CANDIDATES) + 1, &seed, nil, nil, out.baseAddress, 1)
        }
    }
    #expect(tooMany == CNATIVE_ERR_TOO_MANY)
    let smallOutput = features.withUnsafeBufferPointer { ptr in
        ranked.withUnsafeMutableBufferPointer { out in
            cnative_rank_candidates(ptr.baseAddress, 1, &seed, nil, nil, out.baseAddress, 0)
        }
    }
    #expect(smallOutput == CNATIVE_ERR_OUTPUT_TOO_SMALL)

    var nanFeatures = features
    nanFeatures[0].artist_affinity = Double.nan
    #expect(nativeRank(nanFeatures, seed: nativeSeed()).status == CNATIVE_ERR_INVALID_INPUT)
    var infiniteFeatures = features
    infiniteFeatures[0].play_score = Double.infinity
    #expect(nativeRank(infiniteFeatures, seed: nativeSeed()).status == CNATIVE_ERR_INVALID_INPUT)
    var rangeFeatures = features
    rangeFeatures[0].skip_penalty = 1.5
    #expect(nativeRank(rangeFeatures, seed: nativeSeed()).status == CNATIVE_ERR_INVALID_INPUT)
    var flagFeatures = features
    flagFeatures[0].liked = 2
    #expect(nativeRank(flagFeatures, seed: nativeSeed()).status == CNATIVE_ERR_INVALID_INPUT)
    var durationFeatures = features
    durationFeatures[0].duration_seconds = -5
    #expect(nativeRank(durationFeatures, seed: nativeSeed()).status == CNATIVE_ERR_INVALID_INPUT)
    var badWeights = cnative_default_weights()
    badWeights.skip_penalty = -1
    let badWeightsStatus = features.withUnsafeBufferPointer { ptr in
        ranked.withUnsafeMutableBufferPointer { out in
            cnative_rank_candidates(ptr.baseAddress, 1, &seed, &badWeights, nil, out.baseAddress, 1)
        }
    }
    #expect(badWeightsStatus == CNATIVE_ERR_INVALID_INPUT)
    var nanWeights = cnative_default_weights()
    nanWeights.recency = Double.nan
    let nanWeightsStatus = features.withUnsafeBufferPointer { ptr in
        ranked.withUnsafeMutableBufferPointer { out in
            cnative_rank_candidates(ptr.baseAddress, 1, &seed, &nanWeights, nil, out.baseAddress, 1)
        }
    }
    #expect(nanWeightsStatus == CNATIVE_ERR_INVALID_INPUT)
}

// MARK: - Swift wrapper

@Test func nativeTasteEngineIdentity() {
    let engine = NativeTasteEngine()
    #expect(engine.id == "native-taste")
    #expect(engine.displayName == "Native Taste")
}

@Test func nativeEngineReturnsOnlyCatalogResolvedSongs() async throws {
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let seed = nativeTasteSong("seed", artist: "Seed Artist")
    let catalog = NativeFakeCatalog(radioSongs: [
        nativeTasteSong("fresh-a", artist: "Fresh A"),
        nativeTasteSong("fresh-b", artist: "Fresh B"),
        Song(videoId: "", title: "No id", artist: "Nobody"),
        Song(videoId: "local", title: "Local", artist: "Local Artist", localFileName: "local.mp3"),
        seed,
        nativeTasteSong("playlist", artist: "Playlist Artist"),
        nativeTasteSong("excluded", artist: "Excluded Artist"),
    ])
    let engine = NativeTasteEngine(catalog: catalog, memory: MusicMemorySnapshot(), now: now)
    let context = RecommendationContext(
        seedSong: seed,
        playlistSongs: [nativeTasteSong("playlist", artist: "Playlist Artist")],
        excludedVideoIds: ["excluded"]
    )
    let result = try await engine.recommend(context: context, limit: 10)
    #expect(result.map(\.videoId) == ["fresh-a", "fresh-b"])
}

@Test func nativeEngineOrdersLikedAboveSkipped() async throws {
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let seed = nativeTasteSong("seed", artist: "Seed Artist")
    let catalog = NativeFakeCatalog(radioSongs: [
        nativeTasteSong("skipped", artist: "Same Artist"),
        nativeTasteSong("neutral", artist: "Other Artist"),
        nativeTasteSong("liked", artist: "Same Artist"),
    ])
    let engine = NativeTasteEngine(catalog: catalog, memory: nativeTasteMemory(now: now), now: now)
    let context = RecommendationContext(seedSong: seed, playlistSongs: [], excludedVideoIds: [])
    let result = try await engine.recommend(context: context, limit: 10)
    #expect(result.map(\.videoId) == ["liked", "neutral", "skipped"])
}

@Test func nativeEngineExcludesOwnedSongsFromStore() async throws {
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("NativeTasteEngineTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LibraryStore(directory: directory)
    let seed = nativeTasteSong("seed", artist: "Seed Artist")
    let owned = nativeTasteSong("owned", artist: "Owned Artist")
    store.recordPlay(seed, at: now.addingTimeInterval(-3_600))
    _ = store.toggleLike(owned)
    let catalog = NativeFakeCatalog(radioSongs: [
        owned,
        nativeTasteSong("fresh", artist: "Fresh Artist"),
    ])
    let engine = NativeTasteEngine(catalog: catalog, libraryStore: store, memory: MusicMemorySnapshot(), now: now)
    let context = RecommendationContext(seedSong: seed, playlistSongs: [], excludedVideoIds: [])
    let result = try await engine.recommend(context: context, limit: 10)
    #expect(result.map(\.videoId) == ["fresh"])
}

@Test func nativeEngineReturnsEmptyWhenCatalogIsEmpty() async throws {
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let seed = nativeTasteSong("seed", artist: "Seed Artist")
    let engine = NativeTasteEngine(catalog: NativeFakeCatalog(radioSongs: []), memory: MusicMemorySnapshot(), now: now)
    let context = RecommendationContext(seedSong: seed, playlistSongs: [], excludedVideoIds: [])
    let empty = try await engine.recommend(context: context, limit: 10)
    #expect(empty.isEmpty)
    let zeroLimit = try await engine.recommend(context: context, limit: 0)
    #expect(zeroLimit.isEmpty)
}

@Test func nativeEngineRespectsLimit() async throws {
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let seed = nativeTasteSong("seed", artist: "Seed Artist")
    let songs = (0..<5).map { nativeTasteSong("song-\($0)", artist: "Artist \($0)") }
    let engine = NativeTasteEngine(catalog: NativeFakeCatalog(radioSongs: songs), memory: MusicMemorySnapshot(), now: now)
    let context = RecommendationContext(seedSong: seed, playlistSongs: [], excludedVideoIds: [])
    let result = try await engine.recommend(context: context, limit: 2)
    #expect(result.count == 2)
}
