import Foundation
import Testing
@testable import OpenTuneCore

private enum StubCatalogError: Error {
    case failed
}

private final class RecommendationQueryRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var queries: [String] {
        lock.withLock { storage }
    }

    func append(_ query: String) {
        lock.withLock { storage.append(query) }
    }
}

private struct StubCatalogSource: RecommendationCatalogSource {
    var radio: [Song] = []
    var searchDefault: [Song] = []
    var searchBySubstring: [String: [Song]] = [:]
    var throwOnRadio = false
    var throwOnSearch = false
    var recorder: RecommendationQueryRecorder?

    func radio(after song: Song) async throws -> [Song] {
        if throwOnRadio { throw StubCatalogError.failed }
        return radio
    }

    func searchSongs(_ query: String) async throws -> [Song] {
        if throwOnSearch { throw StubCatalogError.failed }
        recorder?.append(query)
        let lower = query.lowercased()
        for (key, songs) in searchBySubstring where lower.contains(key) {
            return songs
        }
        return searchDefault
    }
}

private func testSong(_ id: String, artist: String = "Artist", genre: String? = nil, title: String? = nil) -> Song {
    Song(videoId: id, title: title ?? "Title \(id)", artist: artist, durationText: "3:00", genre: genre)
}

private func testContext(seed: Song, playlist: [Song] = [], excluded: Set<String> = []) -> RecommendationContext {
    RecommendationContext(seedSong: seed, playlistSongs: playlist, excludedVideoIds: excluded)
}

private func makeStore() -> (store: LibraryStore, directory: URL) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("recommendation-engine-tests-\(UUID().uuidString)", isDirectory: true)
    return (LibraryStore(directory: directory.appendingPathComponent("library", isDirectory: true)), directory)
}

private func dateAt(hour: Int) -> Date {
    var components = DateComponents()
    components.year = 2025
    components.month = 10
    components.day = 9
    components.hour = hour
    components.minute = 0
    return Calendar.current.date(from: components) ?? Date()
}

private let day: TimeInterval = 86_400

@Test func similarityReturnsOnlyCatalogResolvedSongs() async throws {
    let radio = [testSong("r1", artist: "Seed Artist"), testSong("r2", artist: "Other Artist")]
    let engine = SimilarityRecommendationEngine(catalog: StubCatalogSource(radio: radio, searchDefault: [testSong("s1", artist: "Seed Artist")]))
    let results = try await engine.recommend(context: testContext(seed: testSong("seed", artist: "Seed Artist")), limit: 10)
    #expect(!results.isEmpty)
    #expect(Set(results.map(\.videoId)).isSubset(of: ["r1", "r2", "s1"]))
    #expect(results.map(\.videoId) == ["r1", "r2", "s1"])
}

@Test func similarityDedupesAndExcludesOwnedAndSkipped() async throws {
    let (store, directory) = makeStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let owned = testSong("owned", artist: "Owned Artist", title: "Owned Title")
    let skipped = testSong("skipped", artist: "Skipped Artist", title: "Skipped Title")
    let fresh = testSong("fresh", artist: "Fresh Artist", title: "Fresh Title")
    _ = store.toggleLike(owned)
    store.recordSkip(skipped, at: 1_000)
    let engine = SimilarityRecommendationEngine(
        catalog: StubCatalogSource(radio: [owned, skipped, fresh, fresh], searchDefault: []),
        libraryStore: store
    )
    let results = try await engine.recommend(context: testContext(seed: testSong("seed", artist: "Seed Artist")), limit: 10)
    #expect(results.map(\.videoId) == ["fresh"])
}

@Test func similarityReturnsEmptyWhenCatalogIsEmpty() async throws {
    let engine = SimilarityRecommendationEngine(catalog: StubCatalogSource())
    let context = testContext(seed: testSong("seed", artist: "Seed Artist"))
    #expect(try await engine.recommend(context: context, limit: 10).isEmpty)
    #expect(try await engine.recommend(context: context, limit: 0).isEmpty)
}

@Test func similarityReturnsEmptyWhenCatalogThrows() async throws {
    let engine = SimilarityRecommendationEngine(catalog: StubCatalogSource(throwOnRadio: true, throwOnSearch: true))
    let results = try await engine.recommend(context: testContext(seed: testSong("seed", artist: "Seed Artist")), limit: 10)
    #expect(results.isEmpty)
}

@Test func similarityHonorsContextExcludedIds() async throws {
    let engine = SimilarityRecommendationEngine(catalog: StubCatalogSource(radio: [testSong("x1"), testSong("x2")], searchDefault: []))
    let results = try await engine.recommend(context: testContext(seed: testSong("seed", artist: "Seed Artist"), excluded: ["x1"]), limit: 10)
    #expect(results.map(\.videoId) == ["x2"])
}

@Test func historyTasteReturnsFreshSongsFromTopArtists() async throws {
    let (store, directory) = makeStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let now = Date()
    let played = testSong("played", artist: "Artist A", genre: "Jazz")
    store.recordPlay(played, at: now.addingTimeInterval(-10 * day))
    store.recordPlay(played, at: now.addingTimeInterval(-9 * day))
    store.recordPlay(played, at: now.addingTimeInterval(-8 * day))
    let fresh = [testSong("f1", artist: "Fresh One"), testSong("f2", artist: "Fresh Two")]
    let radio = [testSong("r1", artist: "Radio One")]
    let engine = HistoryTasteRecommendationEngine(
        catalog: StubCatalogSource(radio: radio, searchDefault: fresh),
        libraryStore: store,
        memory: .empty,
        now: now
    )
    let results = try await engine.recommend(context: testContext(seed: played), limit: 10)
    #expect(!results.isEmpty)
    #expect(Set(results.map(\.videoId)).isSubset(of: ["f1", "f2", "r1"]))
    #expect(!results.contains { $0.videoId == "played" })
    #expect(results.contains { $0.videoId == "r1" })
    #expect(results.contains { $0.videoId == "f1" })
}

@Test func historyTasteReturnsEmptyWithNoLocalData() async throws {
    let engine = HistoryTasteRecommendationEngine(catalog: StubCatalogSource(searchDefault: [testSong("f1")]), memory: .empty)
    let results = try await engine.recommend(context: testContext(seed: testSong("seed")), limit: 10)
    #expect(results.isEmpty)
}

@Test func historyTasteExcludesOwnedAndSkipped() async throws {
    let (store, directory) = makeStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let now = Date()
    let owned = testSong("owned", artist: "Artist A", genre: "Jazz", title: "Owned Title")
    let skipped = testSong("skipped", artist: "Skipped Artist", title: "Skipped Title")
    store.recordPlay(owned, at: now.addingTimeInterval(-10 * day))
    store.recordPlay(owned, at: now.addingTimeInterval(-9 * day))
    store.recordSkip(skipped, at: 1_000)
    let fresh = [testSong("f1", artist: "Fresh One"), testSong("f2", artist: "Fresh Two")]
    let engine = HistoryTasteRecommendationEngine(
        catalog: StubCatalogSource(searchDefault: [owned, skipped] + fresh),
        libraryStore: store,
        memory: .empty,
        now: now
    )
    let results = try await engine.recommend(context: testContext(seed: owned), limit: 10)
    #expect(Set(results.map(\.videoId)) == ["f1", "f2"])
}

@Test func moodGenreRanksSeedGenreFirst() async throws {
    let jazz = testSong("jazz1", artist: "Jazz Trio", genre: "Jazz", title: "Jazz Night")
    let metal = testSong("metal1", artist: "Metal Band", genre: "Metal", title: "Metal Night")
    let engine = MoodGenreRecommendationEngine(
        catalog: StubCatalogSource(searchDefault: [metal, jazz]),
        memory: .empty,
        now: dateAt(hour: 22)
    )
    let seed = testSong("seed", artist: "Seed Artist", genre: "Jazz")
    let results = try await engine.recommend(context: testContext(seed: seed, playlist: [testSong("p1", artist: "Playlist Artist", genre: "Jazz")]), limit: 10)
    #expect(results.map(\.videoId) == ["jazz1", "metal1"])
}

@Test func moodGenreReturnsEmptyWhenCatalogIsEmpty() async throws {
    let engine = MoodGenreRecommendationEngine(catalog: StubCatalogSource(), memory: .empty, now: dateAt(hour: 22))
    let results = try await engine.recommend(context: testContext(seed: testSong("seed", genre: "Jazz")), limit: 10)
    #expect(results.isEmpty)
}

@Test func moodGenreDoesNotUseStudyOrLoFiQueriesWithoutListeningEvidence() async throws {
    let recorder = RecommendationQueryRecorder()
    let catalog = StubCatalogSource(searchDefault: [testSong("f1")], recorder: recorder)
    let engine = MoodGenreRecommendationEngine(catalog: catalog, memory: .empty, now: dateAt(hour: 14))
    let seed = testSong("seed", artist: "Metal Band", genre: "Metal", title: "Heavy Metal Thunder")
    _ = try await engine.recommend(context: testContext(seed: seed), limit: 5)
    let queries = recorder.queries.map { $0.lowercased() }
    #expect(!queries.isEmpty)
    #expect(!queries.contains { $0.contains("study") || $0.contains("lo-fi") || $0.contains("lofi") || $0.contains("focus") || $0.contains("relax") || $0.contains("chill") })
}

@Test func moodGenreMayUseFocusQueriesWhenCurrentMusicIsExplicitlyFocusMusic() async throws {
    let recorder = RecommendationQueryRecorder()
    let catalog = StubCatalogSource(searchDefault: [testSong("f1")], recorder: recorder)
    let engine = MoodGenreRecommendationEngine(catalog: catalog, memory: .empty, now: dateAt(hour: 14))
    let seed = testSong("seed", artist: "Focus Ensemble", genre: "Lo-fi", title: "Lo-fi Study Beats")
    _ = try await engine.recommend(context: testContext(seed: seed), limit: 5)
    let queries = recorder.queries.map { $0.lowercased() }
    #expect(queries.contains { $0.contains("focus") || $0.contains("study") || $0.contains("lo-fi") })
}

@Test func djContextDoesNotUseImplicitStudyOrLoFiQueriesWithoutListeningEvidence() async throws {
    let recorder = RecommendationQueryRecorder()
    let catalog = StubCatalogSource(searchDefault: [testSong("f1")], recorder: recorder)
    let engine = DJContextRecommendationEngine(catalog: catalog, memory: .empty, now: dateAt(hour: 14))
    let seed = testSong("seed", artist: "Metal Band", genre: "Metal", title: "Heavy Metal Thunder")
    _ = try await engine.recommend(context: testContext(seed: seed), limit: 5)
    let queries = recorder.queries.map { $0.lowercased() }
    #expect(!queries.isEmpty)
    #expect(!queries.contains { $0.contains("study") || $0.contains("lo-fi") || $0.contains("lofi") || $0.contains("focus") || $0.contains("relax") || $0.contains("chill") })
}

@Test func freshCandidateFetchDoesNotFallBackToBareMoodSearch() async throws {
    let recorder = RecommendationQueryRecorder()
    let catalog = StubCatalogSource(searchDefault: [testSong("f1")], recorder: recorder)
    let profile = ListeningTasteProfile(
        topArtists: [],
        topGenres: [],
        seedSongs: [],
        lateNightSeedSongs: [],
        workoutSeedSongs: [],
        focusSeedSongs: [],
        dominantTimeWindow: .lateNight,
        ownedVideoIds: [],
        ownedDuplicateKeys: [],
        skippedVideoIds: []
    )
    let pool = await RecommendationEngine.fetchFreshCandidates(for: profile, source: catalog)
    #expect(pool.rankedAll.isEmpty)
    #expect(recorder.queries.isEmpty)
}

@Test func rediscoverySurfacesForgottenFavouritesAndUnplayed() async throws {
    let (store, directory) = makeStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let now = dateAt(hour: 12)
    let forgotten = testSong("old1", artist: "Old Artist", title: "Old Title")
    let recent = testSong("recent", artist: "Recent Artist", title: "Recent Title")
    let unplayed = testSong("unplayed", artist: "Unplayed Artist", title: "Unplayed Title")
    _ = store.toggleLike(forgotten)
    store.recordPlay(forgotten, at: now.addingTimeInterval(-40 * day))
    _ = store.toggleLike(recent)
    store.recordPlay(recent, at: now.addingTimeInterval(-1 * day))
    _ = store.toggleLike(unplayed)
    let engine = RediscoveryRecommendationEngine(libraryStore: store, now: now)
    let results = try await engine.recommend(context: testContext(seed: testSong("seed")), limit: 10)
    let ids = Set(results.map(\.videoId))
    #expect(ids.contains("old1"))
    #expect(ids.contains("unplayed"))
    #expect(!ids.contains("recent"))
}

@Test func rediscoveryReturnsEmptyWithNoStore() async throws {
    let engine = RediscoveryRecommendationEngine()
    let results = try await engine.recommend(context: testContext(seed: testSong("seed")), limit: 10)
    #expect(results.isEmpty)
}

@Test func rediscoveryReturnsEmptyWhenLibraryHasNothing() async throws {
    let (store, directory) = makeStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let engine = RediscoveryRecommendationEngine(libraryStore: store)
    let results = try await engine.recommend(context: testContext(seed: testSong("seed")), limit: 10)
    #expect(results.isEmpty)
}

@Test func djContextReturnsCatalogResolvedQueueFits() async throws {
    let fresh = (1...6).map { testSong("f\($0)", artist: "Fresh Artist \($0)") }
    let radio = [testSong("r1", artist: "Radio Artist"), testSong("r2", artist: "Radio Artist")]
    let engine = DJContextRecommendationEngine(
        catalog: StubCatalogSource(radio: radio, searchDefault: fresh),
        memory: .empty,
        now: dateAt(hour: 14)
    )
    let seed = testSong("seed", artist: "DJ Artist", genre: "Soul")
    let playlist = [testSong("p1", artist: "Guest Artist", genre: "Soul")]
    let results = try await engine.recommend(context: testContext(seed: seed, playlist: playlist), limit: 10)
    #expect(!results.isEmpty)
    #expect(Set(results.map(\.videoId)).isSubset(of: Set((fresh + radio).map(\.videoId))))
    #expect(!results.contains { $0.videoId == "seed" || $0.videoId == "p1" })
}

@Test func djContextFallsBackToRadioWhenSearchThrows() async throws {
    let radio = [testSong("r1", artist: "Radio Artist")]
    let engine = DJContextRecommendationEngine(
        catalog: StubCatalogSource(radio: radio, throwOnSearch: true),
        memory: .empty,
        now: dateAt(hour: 14)
    )
    let results = try await engine.recommend(context: testContext(seed: testSong("seed", artist: "DJ Artist")), limit: 10)
    #expect(results.map(\.videoId) == ["r1"])
}

@Test func registryReturnsSixEnginesInMergeOrder() {
    let engines = RecommendationEngines.default(catalog: StubCatalogSource(), memory: .empty)
    #expect(engines.map(\.id) == ["similarity", "history-taste", "mood-genre", "rediscovery", "dj-context", "native-taste"])
    #expect(engines.map(\.displayName) == ["Similar to Seed", "Your Taste", "Mood & Genre", "Rediscover", "DJ Context", "Native Taste"])
}

@Test func systemKeepsAtLeastTenReadyAfterPrefetch() async throws {
    let fresh = (1...6).map { testSong("f\($0)", artist: "Fresh Artist \($0)") }
    let radio = (1...6).map { testSong("r\($0)", artist: "Radio Artist \($0)") }
    let catalog = StubCatalogSource(radio: radio, searchDefault: fresh)
    let system = MusicRecommendationsSystem(catalogSource: catalog)
    for engine in RecommendationEngines.default(catalog: catalog, memory: .empty, now: dateAt(hour: 14)) {
        await system.register(engine)
    }
    let seed = testSong("seed-\(UUID().uuidString)", artist: "Seed Artist", genre: "Jazz")
    await system.prefetch(after: seed, context: .current(seed: seed, playlist: [], excluded: []))
    #expect(await system.readyCount >= MusicRecommendationsSystem.minimumReadyCount)
    let served = await system.nextSongs(count: 3, excluding: [])
    #expect(served.count == 3)
    #expect(Set(served.map(\.videoId)).isSubset(of: Set((fresh + radio).map(\.videoId))))
}

@Test func manualSelectionInvalidatesTheAutoRun() async throws {
    let fresh = (1...6).map { testSong("f\($0)", artist: "Fresh Artist \($0)") }
    let radio = (1...6).map { testSong("r\($0)", artist: "Radio Artist \($0)") }
    let catalog = StubCatalogSource(radio: radio, searchDefault: fresh)
    let system = MusicRecommendationsSystem(catalogSource: catalog)
    for engine in RecommendationEngines.default(catalog: catalog, memory: .empty, now: dateAt(hour: 14)) {
        await system.register(engine)
    }
    let seed = testSong("seed-\(UUID().uuidString)", artist: "Seed Artist", genre: "Jazz")
    await system.prefetch(after: seed, context: .current(seed: seed, playlist: [], excluded: []))
    #expect(await system.readyCount >= MusicRecommendationsSystem.minimumReadyCount)
    let served = await system.nextSongs(count: 2, excluding: [])
    #expect(served.count == 2)
    await system.noteManualSelection()
    #expect(await system.readyCount == 0)
    #expect(await system.nextSongs(count: 2, excluding: []).isEmpty)
    let manual = testSong("manual-\(UUID().uuidString)", artist: "Manual Artist", genre: "Jazz")
    await system.prefetch(after: manual, context: .current(seed: manual, playlist: [], excluded: []))
    #expect(await system.readyCount >= MusicRecommendationsSystem.minimumReadyCount)
}

@Test func contextCarriesOnlySeedPlaylistAndExcludedIds() {
    let context = testContext(seed: testSong("seed"), playlist: [testSong("p1")], excluded: ["x1"])
    let labels = Set(Mirror(reflecting: context).children.compactMap(\.label))
    #expect(labels == RecommendationPrivacy.allowedContextFields)
    #expect(Mirror(reflecting: context).children.count == 3)
    #expect(RecommendationPrivacy.dataNeverLeavesDevice)
    RecommendationPrivacy.assertLocalOnly(context: context)
    let sanitized = RecommendationPrivacy.sanitizedContext(seedSong: testSong("seed"), playlistSongs: [], excludedVideoIds: [])
    #expect(sanitized.seedSong.videoId == "seed")
    RecommendationPrivacy.checkRegistration(RecommendationEngines.default(catalog: StubCatalogSource(), memory: .empty))
}
