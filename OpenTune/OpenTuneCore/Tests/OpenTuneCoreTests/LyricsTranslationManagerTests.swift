import Foundation
import Testing
@testable import OpenTuneCore

private actor MockTranslatorState {
    var translatedCalls: [[String]] = []

    func record(_ lines: [String]) {
        translatedCalls.append(lines)
    }

    func calls() -> [[String]] {
        translatedCalls
    }
}

private struct MockLyricsTranslator: LyricsTranslator {
    let state = MockTranslatorState()

    func translate(lines: [String], from source: Locale.Language?, to target: Locale.Language) async throws -> [String] {
        await state.record(lines)
        return lines.map { "[\(target.minimalIdentifier)] \($0)" }
    }

    func availability(sample: String, from source: Locale.Language?, to target: Locale.Language) async -> LyricsTranslationAvailability {
        .supported
    }
}

private struct FixedLanguageDetector: LyricsLanguageDetector {
    let language: Locale.Language?

    func dominantLanguage(for text: String) -> Locale.Language? {
        language
    }
}

private struct TestSongLanguageDetector: LyricsLanguageDetector {
    func dominantLanguage(for text: String) -> Locale.Language? {
        Locale.Language(identifier: text.hasPrefix("Hola") ? "es-MX" : text.hasPrefix("Hello") ? "en-US" : "fr")
    }
}

@Test func addingReverseRuleOnlyTranslatesMissingSongsAndPersistsCoverage() async throws {
    let fixture = try makeTranslationFixture("LyricsDirections")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache(directory: fixture.dir.appendingPathComponent("sources"))
    let translator = MockLyricsTranslator()
    let english = Song(videoId: "eng", title: "English", artist: "Test")
    let spanish = Song(videoId: "spa", title: "Spanish", artist: "Test")
    let french = Song(videoId: "fra", title: "French", artist: "Test")
    let en = Locale.Language(identifier: "en")
    let es = Locale.Language(identifier: "es")
    let original = Lyrics.plain("Hello", source: "Test")
    await cache.set(original, for: english.videoId)
    await cache.set(.plain("Hola", source: "Test"), for: spanish.videoId)
    await cache.set(.plain("Bonjour", source: "Test"), for: french.videoId)
    func makeManager() -> LyricsTranslationManager {
        LyricsTranslationManager(
            baseDirectory: fixture.dir, translator: translator, languageDetector: TestSongLanguageDetector(),
            lyricsCache: cache, userDefaults: fixture.defaults
        )
    }
    let manager = makeManager()
    manager.preferredTargetLanguage = en
    await manager.translateAllLibraryLyrics([(.liked, [english, spanish])])
    #expect(await translator.state.calls() == [["Hola"]])
    await cache.remove(videoId: spanish.videoId)
    manager.languageTargets = ["es": "en", "en": "es", "*": "original"]
    #expect(manager.targetLanguage(for: original)?.minimalIdentifier == "es")
    #expect(await manager.libraryCoverage().originals.isEmpty)
    let songs = [english, spanish, french]
    await manager.translateAllLibraryLyrics([(.other, songs)])
    #expect(await translator.state.calls() == [["Hola"], ["Hello"]])
    #expect(await manager.cachedTranslation(for: spanish, target: en)?.lines.first?.translated == "[en] Hola")
    #expect(await manager.cachedTranslation(for: english, target: es)?.lines.first?.translated == "[es] Hello")
    let restored = makeManager()
    let coverage = await restored.libraryCoverage()
    #expect(coverage.translated == ["eng", "spa"])
    #expect(coverage.originals == ["fra"])
    await restored.translateAllLibraryLyrics([(.other, songs)])
    #expect(restored.preparationSnapshot().batchTotal == 0)
    #expect(await translator.state.calls().count == 2)
    restored.languageTargets = ["es": "en", "en": "fr", "*": "original"]
    #expect(await restored.libraryCoverage().translated == ["spa"])
    await restored.requestTranslation(for: english, lyrics: original, priority: .nowPlaying)
    await restored.waitUntilIdle()
    #expect(await restored.cachedTranslation(for: english, target: Locale.Language(identifier: "fr")) != nil)
    #expect(await restored.cachedTranslation(for: english, target: es) != nil)
}

@Test func largeLibraryTranslationReusesPersistedResults() async throws {
    let fixture = try makeTranslationFixture("LargeLyricsBatch")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache(directory: fixture.dir.appendingPathComponent("sources"))
    let songs = (0..<550).map { Song(videoId: "bench-\($0)", title: "Song", artist: "Test") }
    for song in songs {
        await cache.set(.plain("Hola \(song.videoId)", source: "Test"), for: song.videoId, at: .distantPast)
    }
    await cache.purgeMemory()
    #expect(await cache.metrics().diskEntries == songs.count)
    #expect(await cache.get(videoId: songs[0].videoId) != nil)
    let translator = MockLyricsTranslator()
    let target = Locale.Language(identifier: "en")
    for _ in 0..<2 {
        let manager = LyricsTranslationManager(
            baseDirectory: fixture.dir, translator: translator,
            languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
            lyricsCache: cache, userDefaults: fixture.defaults
        )
        manager.preferredTargetLanguage = target
        #expect(await manager.translateAndVerifyLibrary([], librarySongs: songs).isEmpty)
        #expect(manager.translatedSongIds(target: target).count == songs.count)
        #expect(await translator.state.calls().count == songs.count)
    }
}

@Test func resumeReconcilesPausedQueueWithEvictedDamagedAndNewSongs() async throws {
    let fixture = try makeTranslationFixture("ResumeReview")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache(directory: fixture.dir)
    let detector = FixedLanguageDetector(language: Locale.Language(identifier: "es"))
    let songs = ["saved", "evicted", "damaged", "paused", "added"].map {
        Song(videoId: $0, title: $0, artist: "Test")
    }
    for song in songs {
        await cache.set(.plain("Hola \(song.videoId)\nAdios", source: "Test"), for: song.videoId)
    }
    func makeManager(_ translator: any LyricsTranslator) -> LyricsTranslationManager {
        LyricsTranslationManager(baseDirectory: fixture.dir, translator: translator, languageDetector: detector,
                                 lyricsCache: cache, userDefaults: fixture.defaults)
    }
    let seed = makeManager(MockLyricsTranslator())
    seed.preferredTargetLanguage = Locale.Language(identifier: "en")
    await seed.translateAllLibraryLyrics([(.liked, Array(songs.prefix(3)))])
    let state = BlockingTranslatorState()
    let paused = makeManager(BlockingLyricsTranslator(state: state))
    let work = Task { await paused.translateAllLibraryLyrics([(.other, [songs[3]])]) }
    await state.waitUntilEntered()
    paused.pauseLibraryTranslation()
    await work.value

    let directory = fixture.dir.appendingPathComponent("TranslationCache")
    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    let saved = try #require(files.first { $0.lastPathComponent.hasPrefix("saved__") })
    var old = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: saved)) as? [String: Any])
    old["cachedAt"] = Date.distantPast.timeIntervalSinceReferenceDate
    let original = try JSONSerialization.data(withJSONObject: old)
    try original.write(to: saved)
    let evicted = try #require(files.first { $0.lastPathComponent.hasPrefix("evicted__") })
    try FileManager.default.removeItem(at: evicted)
    let damaged = try #require(files.first { $0.lastPathComponent.hasPrefix("damaged__") })
    var data = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: damaged)) as? [String: Any])
    var lines = try #require(data["lines"] as? [[String: Any]])
    lines[1]["translated"] = " "
    data["lines"] = lines
    try JSONSerialization.data(withJSONObject: data).write(to: damaged)

    let translator = MockLyricsTranslator()
    let restored = makeManager(translator)
    await restored.runBackgroundLibraryTranslation([(.other, songs)])
    #expect(restored.preparationSnapshot().pending == 1)
    #expect(await translator.state.calls().isEmpty)
    let missing = await restored.translateAndVerifyLibrary([], librarySongs: songs)
    #expect(missing.isEmpty)
    #expect(restored.preparationSnapshot().pending == 0)
    let calls = await translator.state.calls()
    #expect(calls.count == 4)
    #expect(Set(calls.compactMap(\.first)) == ["Hola evicted", "Hola damaged", "Hola paused", "Hola added"])
    #expect(try Data(contentsOf: saved) == original)
    #expect(await makeManager(translator).libraryCoverage().translated == Set(songs.map(\.videoId)))
}

@Test func finalReviewDoesNotAcceptMemoryHitsOrCountMissingLyricsAsReady() async throws {
    let fixture = try makeTranslationFixture("UnresolvedLyrics")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache(directory: fixture.dir)
    let translator = MockLyricsTranslator()
    let manager = LyricsTranslationManager(
        baseDirectory: fixture.dir, translator: translator, languageDetector: TestSongLanguageDetector(),
        lyricsCache: cache, userDefaults: fixture.defaults
    )
    manager.preferredTargetLanguage = Locale.Language(identifier: "en")
    let songs = ["translated", "same", "missing"].map { Song(videoId: $0, title: $0, artist: "Test") }
    await cache.set(.plain("Hola", source: "Test"), for: songs[0].videoId)
    await cache.set(.plain("Hello", source: "Test"), for: songs[1].videoId)
    await cache.set(.plain(" ", source: "Test"), for: songs[2].videoId)
    let missing = await manager.translateAndVerifyLibrary([], librarySongs: songs)
    #expect(missing == ["missing"])
    #expect(await translator.state.calls().count == 1)
    let dir = fixture.dir.appendingPathComponent("TranslationCache")
    let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
    let file = try #require(files.first { $0.lastPathComponent.hasPrefix("translated__") })
    try Data("broken".utf8).write(to: file)
    #expect(await manager.libraryCoverage().translated.isEmpty)
    #expect(await manager.cachedTranslation(for: songs[0], target: Locale.Language(identifier: "en")) == nil)
}

@Test func failedTranslationWriteStaysUnresolvedAndRetryable() async throws {
    let fixture = try makeTranslationFixture("TranslationDiskFailure")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let song = Song(videoId: "offline", title: "Song", artist: "Test")
    let cache = LyricsCache(directory: fixture.dir)
    await cache.set(.plain("Hola", source: "Test"), for: song.videoId)
    let manager = LyricsTranslationManager(
        baseDirectory: fixture.dir, translator: MockLyricsTranslator(), languageDetector: TestSongLanguageDetector(),
        lyricsCache: cache, userDefaults: fixture.defaults
    )
    let target = Locale.Language(identifier: "en")
    manager.preferredTargetLanguage = target
    // Temporarily take the fixture's cache directory offline, leaving source lyrics accessible.
    let dir = fixture.dir.appendingPathComponent("TranslationCache")
    let offline = fixture.dir.appendingPathComponent("offline")
    try FileManager.default.moveItem(at: dir, to: offline)
    #expect(await manager.translateAndVerifyLibrary([], librarySongs: [song]) == [song.videoId])
    #expect(manager.preparationSnapshot().completedThisSession == 0)
    #expect(await manager.cachedTranslation(for: song, target: target) == nil)
    try FileManager.default.moveItem(at: offline, to: dir)
    #expect(await manager.translateAndVerifyLibrary([], librarySongs: [song]).isEmpty)
    #expect(manager.preparationSnapshot().completedThisSession == 1)
}

@Test func preRulesSpanishTranslationSurvivesNewRulesWithoutOriginalLyrics() async throws {
    let fixture = try makeTranslationFixture("LyricsLegacyRules")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache(directory: fixture.dir.appendingPathComponent("sources"))
    let song = Song(videoId: "existing", title: "Song", artist: "Test")
    let translator = MockLyricsTranslator()
    func makeManager() -> LyricsTranslationManager {
        LyricsTranslationManager(
            baseDirectory: fixture.dir, translator: translator, languageDetector: TestSongLanguageDetector(),
            lyricsCache: cache, userDefaults: fixture.defaults
        )
    }
    await cache.set(.plain("Hola", source: "Test"), for: song.videoId)
    await makeManager().translateAllLibraryLyrics([(.other, [song])], target: Locale.Language(identifier: "en"))
    let url = fixture.dir.appendingPathComponent("TranslationCache/translation-index.json")
    let saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    var oldEntries = try #require(saved["entries"] as? [[String: Any]])
    oldEntries[0]["source"] = nil
    try JSONSerialization.data(withJSONObject: oldEntries).write(to: url)
    await cache.remove(videoId: song.videoId)

    let manager = makeManager()
    manager.preferredTargetLanguage = Locale.Language(identifier: "es")
    manager.languageTargets = ["es": "en", "en": "es"]
    #expect(await manager.libraryCoverage().translated == ["existing"])
    await manager.translateAllLibraryLyrics([(.other, [song])])
    #expect(manager.preparationSnapshot().batchTotal == 0)
    #expect(await translator.state.calls() == [["Hola"]])
}

@Test func cachedTranslationSurvivesLyricsCacheEvictionAndRestart() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LyricsTranslationTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let defaultsSuite = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsSuite)!
    defaults.set(true, forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
    defer { defaults.removePersistentDomain(forName: defaultsSuite) }

    let lyricsCache = LyricsCache(directory: dir)
    let song = Song(videoId: "offline-test-song", title: "zxqv-offline-only-title-\(UUID().uuidString)", artist: "zxqv-offline-only-artist")
    let lyrics = Lyrics.plain("Bonjour\nAu revoir\nBonjour", source: "Test")
    await lyricsCache.set(lyrics, for: song.videoId)

    let translator = MockLyricsTranslator()
    let detector = FixedLanguageDetector(language: Locale.Language(identifier: "fr"))
    let target = Locale.Language(identifier: "en")

    let manager1 = LyricsTranslationManager(
        baseDirectory: dir,
        translator: translator,
        languageDetector: detector,
        lyricsCache: lyricsCache,
        userDefaults: defaults
    )
    let firstResult = await manager1.translatedLyrics(for: song, target: target)
    #expect(firstResult?.lines.count == 3)
    #expect(firstResult?.lines[0].translated == "[en] Bonjour")
    #expect(firstResult?.lines[2].translated == "[en] Bonjour")

    let calls = await translator.state.calls()
    #expect(calls.count == 1)
    // Repeated lines are sent once and expanded back onto every occurrence.
    #expect(calls[0] == ["Bonjour", "Au revoir"])

    await lyricsCache.remove(videoId: song.videoId)
    let emptyLyricsCache = LyricsCache(directory: nil)
    let manager2 = LyricsTranslationManager(
        baseDirectory: dir,
        translator: translator,
        languageDetector: detector,
        lyricsCache: emptyLyricsCache,
        userDefaults: defaults
    )

    let offlineCached = await manager2.cachedTranslation(for: song, target: target)
    #expect(offlineCached?.lines.count == 3)
    #expect(offlineCached?.lines[0].translated == "[en] Bonjour")
    #expect(offlineCached?.lines[1].translated == "[en] Au revoir")
    #expect((await translator.state.calls()).count == 1)
    await manager2.translateAllLibraryLyrics([(.other, [song])], target: target)
    #expect(manager2.preparationSnapshot().batchTotal == 0)
    #expect(manager2.preparationSnapshot().failed == 0)
}


@Test func v2MigrationDeletesLegacyTranslationCacheOnlyAndRecordsRegenerationSeeds() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LyricsTranslationMigrationTest-\(UUID().uuidString)", isDirectory: true)
    let translationDir = dir.appendingPathComponent("TranslationCache", isDirectory: true)
    try FileManager.default.createDirectory(at: translationDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let legacy = [
        "formatVersion": 1,
        "recordingId": "legacy-song",
        "lyricsHash": "legacy-hash",
        "sourceLanguage": "es",
        "targetLanguage": "en",
        "provider": "apple-foundation-models",
        "providerRevision": 1,
        "lines": [["original": "Hola", "translated": "Hello"]],
        "cachedAt": 0,
    ] as [String: Any]
    let legacyURL = translationDir.appendingPathComponent("legacy-song.json")
    try JSONSerialization.data(withJSONObject: legacy).write(to: legacyURL)
    let unrelated = dir.appendingPathComponent("OriginalLyricsBackup.txt")
    try "original lyrics must survive".write(to: unrelated, atomically: true, encoding: .utf8)

    let defaultsSuite = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsSuite)!
    defer { defaults.removePersistentDomain(forName: defaultsSuite) }
    let manager = LyricsTranslationManager(
        baseDirectory: dir,
        translator: MockLyricsTranslator(),
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
        userDefaults: defaults
    )

    #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
    #expect(FileManager.default.fileExists(atPath: unrelated.path))
    #expect(manager.v2MigrationSeeds() == [LyricsTranslationV2MigrationSeed(recordingId: "legacy-song", targetLanguage: "en")])
    #expect((try? String(contentsOf: unrelated, encoding: .utf8)) == "original lyrics must survive")
}

@Test func cachedTranslationInvalidatesWhenSourceLyricsChange() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LyricsTranslationHashTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let defaultsSuite = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsSuite)!
    defaults.set(true, forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
    defer { defaults.removePersistentDomain(forName: defaultsSuite) }

    let lyricsCache = LyricsCache(directory: dir)
    let song = Song(videoId: "hash-test-song", title: "Hash Song", artist: "Artist")
    await lyricsCache.set(.plain("Hola mundo", source: "Test"), for: song.videoId)

    let manager = LyricsTranslationManager(
        baseDirectory: dir,
        translator: MockLyricsTranslator(),
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
        lyricsCache: lyricsCache,
        userDefaults: defaults
    )
    let target = Locale.Language(identifier: "en")
    let initial = await manager.translatedLyrics(for: song, target: target)
    #expect(initial != nil)

    await lyricsCache.set(.plain("Adios mundo", source: "Test"), for: song.videoId)
    let invalidated = await manager.cachedTranslation(for: song, target: target)
    #expect(invalidated == nil)
    await manager.translateAllLibraryLyrics([(.other, [song])], target: target)
    #expect(await manager.cachedTranslation(for: song, target: target)?.lines.first?.translated == "[en] Adios mundo")
}

@Test func translateAllLibraryLyricsIndexesAndCachesResults() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LyricsTranslationAllTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let defaultsSuite = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: defaultsSuite)!
    defaults.set(true, forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
    defer { defaults.removePersistentDomain(forName: defaultsSuite) }

    let lyricsCache = LyricsCache(directory: dir)
    let songs = (1...5).map { idx in
        Song(videoId: "lib-song-\(idx)", title: "Song \(idx)", artist: "Artist \(idx)")
    }
    for song in songs {
        await lyricsCache.set(.plain("Hola \(song.title)", source: "Test"), for: song.videoId)
    }

    let translator = MockLyricsTranslator()
    let detector = FixedLanguageDetector(language: Locale.Language(identifier: "es"))
    let target = Locale.Language(identifier: "en")

    let manager = LyricsTranslationManager(
        baseDirectory: dir,
        translator: translator,
        languageDetector: detector,
        lyricsCache: lyricsCache,
        userDefaults: defaults
    )
    manager.isAutomaticTranslationEnabled = false

    await manager.translateAllLibraryLyrics([(.other, songs)], target: target)
    await manager.waitUntilIdle()

    #expect(await manager.cacheEntryCount() == 5)
    #expect(manager.preparationSnapshot().isRunning == false)
    #expect(manager.preparationSnapshot().completedThisSession == 5)

    let indexURL = dir
        .appendingPathComponent("TranslationCache", isDirectory: true)
        .appendingPathComponent("translation-index.json")
    #expect(FileManager.default.fileExists(atPath: indexURL.path))

    let reloaded = LyricsTranslationManager(
        baseDirectory: dir,
        translator: translator,
        languageDetector: detector,
        lyricsCache: lyricsCache,
        userDefaults: defaults
    )
    for song in songs {
        let cached = await reloaded.cachedTranslation(for: song, target: target)
        #expect(cached?.lines.first?.translated == "[en] Hola \(song.title)")
    }
    #expect((await translator.state.calls()).count == 5)
}

@Test func translationCacheLocationIsUnderDisposableCachesDirectory() {
    let translationDir = OpenTuneCacheLocations.directory(for: .translation)
    let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].standardizedFileURL.path
    #expect(translationDir.standardizedFileURL.path.hasPrefix(cachesRoot))
    #expect(translationDir.standardizedFileURL.path.contains("/OpenTune/"))
}



private actor BlockingTranslatorState {
    private var calls = 0
    private var entered: CheckedContinuation<Void, Never>?

    func markEntered() {
        calls += 1
        entered?.resume()
        entered = nil
    }

    func waitUntilEntered() async {
        if calls > 0 { return }
        await withCheckedContinuation { entered = $0 }
    }

    func callCount() -> Int { calls }
}

private struct BlockingLyricsTranslator: LyricsTranslator {
    let state: BlockingTranslatorState

    func translate(lines: [String], from source: Locale.Language?, to target: Locale.Language) async throws -> [String] {
        await state.markEntered()
        try await Task.sleep(for: .seconds(30))
        return lines
    }

    func availability(sample: String, from source: Locale.Language?, to target: Locale.Language) async -> LyricsTranslationAvailability {
        .supported
    }
}

@Test func downloadedPreparationWaitsWhenAutomaticTranslationIsDisabled() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LyricsDownloadedPreparation-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let suite = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.set(true, forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
    defer { defaults.removePersistentDomain(forName: suite) }

    let cache = LyricsCache(directory: dir)
    let song = Song(videoId: "downloaded-prep-song", title: "Downloaded Song", artist: "Artist")
    await cache.set(.plain("Bonjour le monde", source: "Test"), for: song.videoId)
    let translator = MockLyricsTranslator()
    let manager = LyricsTranslationManager(
        baseDirectory: dir,
        translator: translator,
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "fr")),
        lyricsCache: cache,
        userDefaults: defaults
    )
    manager.isAutomaticTranslationEnabled = false

    await manager.enqueueDownloadedPreparation(for: song, target: Locale.Language(identifier: "en"))
    await manager.waitUntilIdle()

    let translated = await manager.cachedTranslation(for: song, target: Locale.Language(identifier: "en"))
    #expect(translated == nil)
    #expect((await translator.state.calls()).isEmpty)
    #expect(manager.preparationSnapshot().pending == 0)
}

@Test func legacyPersistedPreparationJobsWithoutStateResumeAndComplete() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LyricsLegacyBacklog-\(UUID().uuidString)", isDirectory: true)
    let cacheDirectory = dir.appendingPathComponent("TranslationCache", isDirectory: true)
    try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let suite = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.set(true, forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
    defer { defaults.removePersistentDomain(forName: suite) }

    let song = Song(videoId: "legacy-backlog-song", title: "Legacy Song", artist: "Artist")
    let lyricsCache = LyricsCache(directory: dir)
    await lyricsCache.set(.plain("Hola mundo", source: "Test"), for: song.videoId)
    let backlog = """
    [{"videoId":"legacy-backlog-song","title":"Legacy Song","artist":"Artist","target":"en","priority":6,"sequence":1}]
    """
    try Data(backlog.utf8).write(to: cacheDirectory.appendingPathComponent("translation-preparation-jobs.json"))

    let translator = MockLyricsTranslator()
    let manager = LyricsTranslationManager(
        baseDirectory: dir,
        translator: translator,
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
        lyricsCache: lyricsCache,
        userDefaults: defaults
    )
    #expect(manager.preparationSnapshot().pending == 1)

    await manager.resumePersistedJobs()
    await manager.waitUntilIdle()

    #expect(await manager.cachedTranslation(for: song, target: Locale.Language(identifier: "en"))?.lines.first?.translated == "[en] Hola mundo")
    #expect(manager.preparationSnapshot().pending == 0)
    #expect((await translator.state.calls()).count == 1)
}

@Test func cancelAllTranslationsKeepsInFlightPreparationQueuedWithoutRestartingIt() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LyricsCancelBacklog-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let suite = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.set(true, forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
    defer { defaults.removePersistentDomain(forName: suite) }

    let song = Song(videoId: "cancel-backlog-song", title: "Cancel Song", artist: "Artist")
    let cache = LyricsCache(directory: dir)
    await cache.set(.plain("Bonjour", source: "Test"), for: song.videoId)
    let translatorState = BlockingTranslatorState()
    let manager = LyricsTranslationManager(
        baseDirectory: dir,
        translator: BlockingLyricsTranslator(state: translatorState),
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "fr")),
        lyricsCache: cache,
        userDefaults: defaults
    )

    await manager.enqueuePreparation(for: [song], priority: .other, target: Locale.Language(identifier: "en"))
    await translatorState.waitUntilEntered()
    manager.cancelAllTranslations()
    await manager.waitUntilIdle()

    #expect(manager.preparationSnapshot().pending == 1)
    #expect(manager.preparationSnapshot().active == 0)
    #expect(manager.preparationSnapshot().songs.isEmpty)
    #expect(manager.preparationSnapshot().batchProcessed == 0)
    #expect(await translatorState.callCount() == 1)
    let backlogURL = dir
        .appendingPathComponent("TranslationCache", isDirectory: true)
        .appendingPathComponent("translation-preparation-jobs.json")
    let data = try Data(contentsOf: backlogURL)
    let persisted = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    #expect(persisted.first?["state"] as? String == "queued")
}

@Test(arguments: [false, true])
func manualLibraryRunRestoresAfterInterruptionButHonorsExplicitPause(paused: Bool) async throws {
    let fixture = try makeTranslationFixture("LyricsInterrupted")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let song = Song(videoId: "unfinished", title: "Song", artist: "Artist")
    let target = Locale.Language(identifier: "en")
    let cache = LyricsCache(directory: fixture.dir)
    await cache.set(.plain("Bonjour", source: "Test"), for: song.videoId)
    let detector = FixedLanguageDetector(language: Locale.Language(identifier: "fr"))
    let state = BlockingTranslatorState()
    let manager = LyricsTranslationManager(
        baseDirectory: fixture.dir, translator: BlockingLyricsTranslator(state: state),
        languageDetector: detector, lyricsCache: cache, userDefaults: fixture.defaults
    )
    // A manual run can survive with automatic translation off; an explicit
    // pause must survive even with automatic translation on.
    manager.isAutomaticTranslationEnabled = paused
    let run = Task { await manager.translateAllLibraryLyrics([(.other, [song])], target: target) }
    await state.waitUntilEntered()
    if paused { manager.pauseLibraryTranslation() } else { manager.cancelAllTranslations() }
    await run.value

    let translator = MockLyricsTranslator()
    let restored = LyricsTranslationManager(
        baseDirectory: fixture.dir, translator: translator, languageDetector: detector,
        lyricsCache: cache, userDefaults: fixture.defaults
    )
    #expect(restored.preparationSnapshot().pending == 1)
    await restored.runBackgroundLibraryTranslation([], target: target)
    if paused {
        #expect(restored.preparationSnapshot().pending == 1)
        #expect(await translator.state.calls().isEmpty)
        await restored.translateAllLibraryLyrics([], target: target)
    }
    #expect(restored.preparationSnapshot().pending == 0)
    #expect(restored.preparationSnapshot().completedThisSession == 1)
    #expect(await translator.state.calls() == [["Bonjour"]])
}

@Test func downloadedPreparationReusesACompletedTranslation() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LyricsDownloadedCacheReuse-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let suite = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.set(true, forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
    defer { defaults.removePersistentDomain(forName: suite) }

    let song = Song(videoId: "downloaded-cache-reuse", title: "Cached Song", artist: "Artist")
    let cache = LyricsCache(directory: dir)
    await cache.set(.plain("Hola otra vez", source: "Test"), for: song.videoId)
    let translator = MockLyricsTranslator()
    let manager = LyricsTranslationManager(
        baseDirectory: dir,
        translator: translator,
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
        lyricsCache: cache,
        userDefaults: defaults
    )
    let target = Locale.Language(identifier: "en")
    #expect(await manager.translatedLyrics(for: song, target: target) != nil)

    await manager.enqueueDownloadedPreparation(for: song, target: target)
    await manager.waitUntilIdle()

    #expect((await translator.state.calls()).count == 1)
    #expect(manager.preparationSnapshot().pending == 0)
}

private struct DraftAndRefineTranslator: LyricsRefiningTranslator {
    let state = MockTranslatorState()
    let refinedState = MockTranslatorState()

    func translate(lines: [String], from source: Locale.Language?, to target: Locale.Language) async throws -> [String] {
        await state.record(lines)
        return lines.map { "[draft] \($0)" }
    }

    func availability(sample: String, from source: Locale.Language?, to target: Locale.Language) async -> LyricsTranslationAvailability {
        .supported
    }

    func canRefine(provider: String, from source: Locale.Language?, to target: Locale.Language) async -> Bool {
        provider == LyricsTranslationManager.providerIdentifier
    }

    func refine(
        lines: [String], from source: Locale.Language?, to target: Locale.Language
    ) async throws -> (lines: [String], provider: String) {
        await refinedState.record(lines)
        return (lines.map { "[refined] \($0)" }, LyricsTranslationManager.modelProviderIdentifier)
    }
}

private func makeTranslationFixture(_ name: String) throws -> (dir: URL, defaults: UserDefaults, suite: String) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let suite = "test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.set(true, forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
    return (dir, defaults, suite)
}

@Test func identicalLyricsOnAnotherRecordingReuseTheFinishedTranslation() async throws {
    let fixture = try makeTranslationFixture("LyricsTwinReuse")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache(directory: fixture.dir)
    let original = Song(videoId: "twin-original", title: "Song", artist: "Artist")
    let remaster = Song(videoId: "twin-remaster", title: "Song (Remastered)", artist: "Artist")
    for song in [original, remaster] {
        await cache.set(.plain("Hola\nAdios\nHola", source: "Test"), for: song.videoId)
    }
    let translator = MockLyricsTranslator()
    let manager = LyricsTranslationManager(
        baseDirectory: fixture.dir,
        translator: translator,
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
        lyricsCache: cache,
        userDefaults: fixture.defaults
    )
    let target = Locale.Language(identifier: "en")
    #expect(await manager.translatedLyrics(for: original, target: target) != nil)
    let reused = await manager.translatedLyrics(for: remaster, target: target)

    #expect(reused?.lines.map(\.translated) == ["[en] Hola", "[en] Adios", "[en] Hola"])
    #expect((await translator.state.calls()).count == 1)
    #expect(await manager.cacheEntryCount() == 2)
}

@Test func libraryRunDraftsEverySongWithoutRefiningBulkPriorities() async throws {
    let fixture = try makeTranslationFixture("LyricsGroupedRun")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache(directory: fixture.dir)
    let songs = (1...11).map { Song(videoId: "group-song-\($0)", title: "Song \($0)", artist: "Artist") }
    for song in songs {
        await cache.set(.plain("Hola \(song.title)", source: "Test"), for: song.videoId)
    }
    let translator = DraftAndRefineTranslator()
    let manager = LyricsTranslationManager(
        baseDirectory: fixture.dir,
        translator: translator,
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
        lyricsCache: cache,
        userDefaults: fixture.defaults
    )
    let target = Locale.Language(identifier: "en")
    await manager.translateAllLibraryLyrics([(.other, songs)], target: target)
    await manager.waitUntilIdle()

    for song in songs {
        let cached = await manager.cachedTranslation(for: song, target: target)
        #expect(cached?.lines.first?.translated == "[draft] Hola \(song.title)")
    }
    let snapshot = manager.preparationSnapshot()
    #expect(snapshot.completedThisSession == 11)
    #expect(snapshot.isRunning == false)
    #expect(snapshot.pending == 0)
    #expect((await translator.refinedState.calls()).isEmpty)
}

@Test func nowPlayingDraftIsShownImmediatelyThenRefinedInPlace() async throws {
    let fixture = try makeTranslationFixture("LyricsRefinement")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache(directory: fixture.dir)
    let song = Song(videoId: "refine-song", title: "Song", artist: "Artist")
    await cache.set(.plain("Hola\nAdios\nHola", source: "Test"), for: song.videoId)
    let translator = DraftAndRefineTranslator()
    let manager = LyricsTranslationManager(
        baseDirectory: fixture.dir,
        translator: translator,
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
        lyricsCache: cache,
        userDefaults: fixture.defaults
    )
    let target = Locale.Language(identifier: "en")
    let draft = await manager.translatedLyrics(for: song, target: target)
    #expect(draft?.lines.map(\.translated) == ["[draft] Hola", "[draft] Adios", "[draft] Hola"])

    var refined: TranslatedLyrics?
    for _ in 0..<200 {
        refined = await manager.cachedTranslation(for: song, target: target)
        if refined?.lines.first?.translated == "[refined] Hola" { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    #expect(refined?.lines.map(\.translated) == ["[refined] Hola", "[refined] Adios", "[refined] Hola"])
    #expect(await translator.refinedState.calls() == [["Hola", "Adios"]])

    _ = await manager.translatedLyrics(for: song, target: target)
    try await Task.sleep(for: .milliseconds(100))
    #expect((await translator.refinedState.calls()).count == 1)
    #expect(manager.preparationSnapshot().completedThisSession == 1)
}

@Test func compactPassagesPreserveBoundariesOrRequireIndividualRetry() throws {
    let sources = ["Hola", "Adios", "Uno | Dos", "Ven", "Vuelve"]
    let passages = LyricsTranslationPassage.plan(sources, compact: true)
    #expect(passages.map(\.text) == ["Hola | Adios", "Uno | Dos", "Ven | Vuelve"])
    let first = try #require(passages.first)
    #expect(first.decoded("Hello| Goodbye ") == ["Hello", "Goodbye"])
    #expect(first.decoded("Hello Goodbye") == nil)
    #expect(first.decoded("Hello | | Goodbye") == nil)
    #expect(first.decoded("Hello | ") == nil)
    #expect(first.decoded("Hello | Good\nbye") == nil)
    let aligned = LyricsTranslationPassage(lines: ["Hola", "Como estas", "Hoy", "Manana"])
    #expect(aligned.decoded("Hello | Note: unclear | Today | Tomorrow") == ["Hello", nil, "Today", "Tomorrow"])
    #expect(passages[1].decoded("One | Two") == ["One | Two"])
    #expect(LyricsTranslationPassage.plan(first.lines, compact: false).map(\.text) == first.lines)
    let long = String(repeating: "a", count: 401)
    let many = (1...24).map { "Line \($0)" } + [long, "End"]
    let bounded = LyricsTranslationPassage.plan(many, compact: true)
    #expect(bounded.flatMap(\.lines) == many)
    #expect(bounded.allSatisfy { $0.lines.count == 1 || ($0.lines.count <= 8 && $0.text.utf8.count <= 400) })
}

@Test func libraryBatchDrainsPastQueueCapacityWithoutCountingSkippedLyricsAsTranslations() async throws {
    let fixture = try makeTranslationFixture("LyricsQueueCapacity")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache()
    let songs = (0..<64).map { Song(videoId: "queue-\($0)", title: "Track \($0)", artist: "Artist") }
    for (index, song) in songs.enumerated() {
        let text = index.isMultiple(of: 8) ? "  \n " : "Hola \(index)"
        await cache.set(.plain(text, source: "Test"), for: song.videoId)
    }
    let translator = MockLyricsTranslator()
    let manager = LyricsTranslationManager(
        baseDirectory: fixture.dir, translator: translator,
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
        lyricsCache: cache, userDefaults: fixture.defaults
    )
    let target = Locale.Language(identifier: "en")
    await manager.translateAllLibraryLyrics([(.liked, songs), (.other, songs)], target: target)
    let snapshot = manager.preparationSnapshot()
    #expect(snapshot.batchTotal == 64)
    #expect(snapshot.batchProcessed == 64)
    #expect(snapshot.pending == 0)
    #expect(snapshot.failed == 8)
    #expect(snapshot.completedThisSession == 56)
    #expect(await translator.state.calls().count == 56)
    #expect(manager.translatedSongIds(target: target).count == 56)
}

private struct ProgressTranslator: LyricsTranslator {
    let started = BlockingTranslatorState()
    let release = BlockingTranslatorState()

    func translate(lines: [String], from source: Locale.Language?, to target: Locale.Language) async throws -> [String] {
        await started.markEntered()
        await release.waitUntilEntered()
        return lines.map { "Translated: \($0)" }
    }

    func translateReportingProvider(
        lines: [String], from source: Locale.Language?, to target: Locale.Language, progress: LyricsBatchProgress?
    ) async throws -> (lines: [String], provider: String) {
        progress?(1)
        return (try await translate(lines: lines, from: source, to: target), providerIdentifier)
    }

    func availability(sample: String, from source: Locale.Language?, to target: Locale.Language) async -> LyricsTranslationAvailability {
        .supported
    }
}

@Test func libraryProgressShowsUniqueLinesBeforeCommittingTheTimedSong() async throws {
    let fixture = try makeTranslationFixture("LyricsLiveProgress")
    defer {
        try? FileManager.default.removeItem(at: fixture.dir)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }
    let cache = LyricsCache(directory: fixture.dir)
    let song = Song(videoId: "live", title: "Live", artist: "Artist")
    let lines = ["Hola", "Adios", "Hola"].enumerated().map {
        LyricLine(startMs: Int64($0.offset * 1000), endMs: Int64(($0.offset + 1) * 1000), text: $0.element)
    }
    await cache.set(.synced(lines, source: "Test"), for: song.videoId)
    let apple = ProgressTranslator()
    let router = RoutedLyricsTranslator(apple: apple, model: MockLyricsTranslator(), userDefaults: fixture.defaults)
    let manager = LyricsTranslationManager(
        baseDirectory: fixture.dir, translator: router,
        languageDetector: FixedLanguageDetector(language: Locale.Language(identifier: "es")),
        lyricsCache: cache, userDefaults: fixture.defaults
    )
    manager.translationEngine = .fastest
    let target = Locale.Language(identifier: "en")
    let run = Task { await manager.translateAllLibraryLyrics([(.other, [song, song])], target: target) }
    await apple.started.waitUntilEntered()
    let snapshot = manager.preparationSnapshot()
    #expect(snapshot.batchTotal == 1)
    #expect(snapshot.batchProcessed == 0)
    #expect(snapshot.pending == 0)
    #expect(snapshot.songs.first?.title == song.title)
    #expect(snapshot.songs.first?.completedLines == 1)
    #expect(snapshot.songs.first?.totalLines == 2)
    #expect(snapshot.progressUnits.completed * 2 == snapshot.progressUnits.total)
    #expect(await manager.cachedTranslation(for: song, target: target) == nil)
    await apple.release.markEntered()
    await run.value

    let done = manager.preparationSnapshot()
    #expect(done.songs.isEmpty)
    #expect(done.batchProcessed == 1)
    #expect(done.completedThisSession == 1)
    #expect(done.lastTranslatedTitle == song.title)
    let cached = try #require(await manager.cachedTranslation(for: song, target: target))
    #expect(cached.lines.map(\.startTime) == [0, 1, 2])
    #expect(cached.lines.map(\.translated) == ["Translated: Hola", "Translated: Adios", "Translated: Hola"])
}

@Test func localTranslationChecksFlagOnlyImplausibleLines() {
    let sources = ["Te quiero mucho, mi amor", "No me dejes solo esta noche", "Oh oh oh", "Baila conmigo hasta el amanecer"]
    let good = ["I love you so much, my love", "Don't leave me alone tonight", "Oh oh oh", "Dance with me until dawn"]
    #expect(LyricsTranslationChecks.suspectIndices(sources: sources, translations: good).isEmpty)

    var untranslated = good
    untranslated[1] = "no me dejes solo esta noche"
    #expect(LyricsTranslationChecks.suspectIndices(sources: sources, translations: untranslated) == [1])

    var runaway = good
    runaway[2] = String(repeating: "oh ", count: 60)
    #expect(LyricsTranslationChecks.suspectIndices(sources: sources, translations: runaway) == [2])

    #expect(LyricsTranslationChecks.suspectIndices(sources: sources, translations: sources).isEmpty)

    let plan = LyricsTranslationManager.uniqueLinePlan(for: ["Hola", "", " Hola ", "Adios"])
    #expect(plan.unique == ["Hola", "Adios"])
    #expect(plan.slots == [0, nil, 0, 1])
}
