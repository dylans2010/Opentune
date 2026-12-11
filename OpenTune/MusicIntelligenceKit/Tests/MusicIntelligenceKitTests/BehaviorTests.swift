import XCTest
@testable import MusicIntelligenceKit

func makeItem(
    _ id: String,
    artist: String,
    genre: String? = nil,
    energy: Double? = nil,
    year: Int? = nil,
    local: Bool = false
) -> MIMusicItem {
    MIMusicItem(
        id: id, title: "Track \(id)", artist: artist, albumID: "album-\(artist)",
        genre: genre, releaseYear: year, durationSeconds: 210, isLocal: local,
        tempoBPM: energy.map { 90 + $0 * 60 }, energy: energy
    )
}

func freshDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("mi-tests-\(UUID().uuidString)")
}

func makeIntelligence(directory: URL, policy: IntelligencePrivacyPolicy = .default) async -> MusicIntelligence {
    let intelligence = MusicIntelligence(policy: policy)
    await intelligence.start(directory: directory)
    return intelligence
}

final class BehaviorTests: XCTestCase {
    func testSearchOriginAnchorBeatsHistoricalFavourites() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)

        var pool: [MIMusicItem] = []
        for index in 0..<20 { pool.append(makeItem("habit-\(index)", artist: "Comfort Artist", genre: "pop")) }
        for index in 0..<6 { pool.append(makeItem("anchor-\(index)", artist: "Chosen Artist", genre: "jazz")) }
        await intelligence.register(pool)
        let anchorSong = pool.first { $0.artist == "Chosen Artist" }!

        // Build a strong long-term habit for completely unrelated music.
        var history: [MIEvent] = []
        for index in 0..<40 {
            history.append(.playback(
                .playbackCompleted, item: pool[index % 20],
                at: Date().addingTimeInterval(Double(index) - 3_600),
                origin: "library"
            ))
        }
        await intelligence.record(history)

        await intelligence.beginSession()
        await intelligence.record(.playback(
            .playbackStarted, item: anchorSong, surface: "player", origin: "search"
        ))

        let ranked = await intelligence.rank(MIRequest(objective: .forYou, limit: 5))
        XCTAssertEqual(ranked.count, 5)
        let topArtists = ranked.prefix(2).map(\.item.artist)
        XCTAssertTrue(
            topArtists.contains("Chosen Artist"),
            "Session anchor must outrank unrelated history, got \(topArtists)"
        )
    }

    func testTechnicalInterruptionDoesNotTeachDislike() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)
        let song = makeItem("fragile", artist: "Interrupted", genre: "ambient")
        await intelligence.register([song])

        var events: [MIEvent] = []
        for index in 0..<12 {
            events.append(.playback(
                .playbackFailed, item: song, at: Date().addingTimeInterval(Double(-index) * 60),
                listened: 0.1
            ))
        }
        await intelligence.record(events)

        let summary = await intelligence.preferenceSummary(limit: 20)
        let songPreference = summary.first { $0.key == "song:fragile" }
        XCTAssertNil(songPreference, "A failed stream must not create a taste signal")
    }

    func testPrivateSessionStoresNothing() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)
        let song = makeItem("private", artist: "Quiet", genre: "ambient")
        await intelligence.register([song])

        await intelligence.beginPrivateSession()
        await intelligence.record(.playback(.playbackCompleted, item: song))
        let status = await intelligence.status()
        XCTAssertEqual(status.eventCount, 0)
        XCTAssertTrue(status.policy.isPrivateSession)
        let summary = await intelligence.preferenceSummary(limit: 10)
        XCTAssertTrue(summary.isEmpty)

        await intelligence.endPrivateSession()
        await intelligence.record(.playback(.playbackCompleted, item: song))
        let after = await intelligence.status()
        XCTAssertEqual(after.eventCount, 1)
    }

    func testSearchQueryTextIsRedacted() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)

        await intelligence.record(.search(.searchSubmitted, query: "sam@example.com"))
        await intelligence.record(.search(.searchSubmitted, query: "https://example.com/list"))
        await intelligence.record(.search(.searchSubmitted, query: "call 5551234567"))
        await intelligence.record(.search(.searchSubmitted, query: "  lost   in translation "))

        let stored = await intelligence.recentSearchQueries(limit: 10)
        XCTAssertEqual(stored, ["lost in translation"], "Only music text may be stored")
    }

    func testSearchQueryRecordingCanBeDisabled() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(
            directory: directory,
            policy: IntelligencePrivacyPolicy(recordSearchQueries: false)
        )
        await intelligence.record(.search(.searchSubmitted, query: "radiohead"))
        let status = await intelligence.status()
        XCTAssertEqual(status.eventCount, 0)
    }

    func testPreferencesSurviveRestart() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let song = makeItem("persist", artist: "Durable", genre: "rock")
        let first = await makeIntelligence(directory: directory)
        await first.register([song])
        var events: [MIEvent] = []
        for index in 0..<15 {
            events.append(.playback(
                .liked, item: song, at: Date().addingTimeInterval(Double(-index) * 3_600)
            ))
        }
        await first.record(events)
        await first.flush()

        let second = await makeIntelligence(directory: directory)
        let summary = await second.preferenceSummary(limit: 20)
        let artist = summary.first { $0.key == "artist:durable" }
        XCTAssertNotNil(artist)
        XCTAssertGreaterThan(artist?.value ?? 0, 0.6)
    }

    func testNaturalLanguageResolvesOnlyRealHistory() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)
        let old = makeItem("old", artist: "Once", genre: "folk")
        let recent = makeItem("recent", artist: "Now", genre: "folk")
        await intelligence.register([old, recent])

        await intelligence.record(.playback(
            .playbackCompleted, item: old,
            at: Date().addingTimeInterval(-120 * 86_400), listened: 1
        ))
        await intelligence.record(.playback(
            .playbackCompleted, item: old,
            at: Date().addingTimeInterval(-121 * 86_400), listened: 1
        ))
        await intelligence.record(.playback(
            .playbackCompleted, item: recent, listened: 1
        ))

        let resolved = await intelligence.resolve("songs I haven't heard in a while")
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.intent.kind, .notHeardRecently)
        XCTAssertEqual(resolved?.itemIDs, ["old"])
        XCTAssertFalse(resolved?.explanation.isEmpty ?? true)
    }

    func testArtistDiversityIsEnforced() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)
        var pool: [MIMusicItem] = []
        for index in 0..<10 { pool.append(makeItem("same-\(index)", artist: "Only Artist", genre: "pop")) }
        for index in 0..<10 { pool.append(makeItem("other-\(index)", artist: "Artist \(index)", genre: "pop")) }
        await intelligence.register(pool)

        let ranked = await intelligence.rank(MIRequest(objective: .forYou, limit: 6, artistDiversity: 2))
        let repeats = ranked.filter { $0.item.artist == "Only Artist" }.count
        XCTAssertLessThanOrEqual(repeats, 3, "Diversity must stop one artist taking the queue")
        XCTAssertEqual(Set(ranked.map(\.item.id)).count, ranked.count, "No duplicates")
    }

    func testSelectionFeedbackImprovesRanking() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)
        var pool: [MIMusicItem] = []
        for index in 0..<12 {
            pool.append(makeItem("cand-\(index)", artist: "Artist \(index % 4)", genre: "electronic", energy: 0.5))
        }
        await intelligence.register(pool)
        let target = pool[7]

        let before = await intelligence.rank(MIRequest(objective: .forYou, limit: 12))
        let beforePosition = before.firstIndex { $0.item.id == target.id } ?? .max

        for _ in 0..<6 {
            await intelligence.markSelected(target, surface: "home")
        }
        let after = await intelligence.rank(MIRequest(objective: .forYou, limit: 12))
        let afterPosition = after.firstIndex { $0.item.id == target.id } ?? .max
        XCTAssertLessThan(afterPosition, beforePosition, "Selecting a recommendation must move it up")
    }

    func testDJSteeringBlocksCurrentArtist() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)
        var pool: [MIMusicItem] = []
        for index in 0..<8 { pool.append(makeItem("a-\(index)", artist: "Blocked Artist", genre: "trap")) }
        for index in 0..<8 { pool.append(makeItem("b-\(index)", artist: "Open Artist", genre: "house")) }
        await intelligence.register(pool)
        await intelligence.beginSession()
        await intelligence.record(.playback(
            .playbackStarted, item: pool[0], surface: "dj", origin: "dj"
        ))

        let segment = await intelligence.rankDJ(
            mode: .forYou, instruction: "stop playing this artist", limit: 6
        )
        XCTAssertEqual(segment.steer.action, .blockCurrentArtist)
        XCTAssertFalse(segment.picks.isEmpty)
        XCTAssertFalse(segment.picks.contains { $0.item.artist == "Blocked Artist" })
    }

    func testDJModesProduceDifferentProfiles() {
        let discover = DJModeProfile.profile(for: .discover)
        let favorites = DJModeProfile.profile(for: .favorites)
        let focus = DJModeProfile.profile(for: .focus)
        XCTAssertNotEqual(discover.novelty, favorites.novelty)
        XCTAssertNotEqual(discover.libraryShare, favorites.libraryShare)
        XCTAssertNotEqual(focus.energyTarget, discover.energyTarget)
        XCTAssertEqual(DJModeProfile.profile(for: .forYou).objective, .forYou)
    }

    func testClearAllRemovesLearnedData() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)
        let song = makeItem("clear", artist: "Gone", genre: "pop")
        await intelligence.register([song])
        for _ in 0..<5 { await intelligence.record(.playback(.liked, item: song)) }
        await intelligence.clear(.all)

        let summary = await intelligence.preferenceSummary(limit: 10)
        XCTAssertTrue(summary.isEmpty)
        let status = await intelligence.status()
        XCTAssertEqual(status.eventCount, 0)
    }

    func testRetentionPrunesOldEvents() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try LocalStorageEngine(directory: directory)
        let song = makeItem("old", artist: "Past", genre: "pop")
        _ = try await storage.append([
            .playback(.playbackCompleted, item: song, at: Date().addingTimeInterval(-400 * 86_400)),
            .playback(.playbackCompleted, item: song),
        ])
        let removed = try await storage.prune(olderThan: Date().addingTimeInterval(-180 * 86_400))
        XCTAssertEqual(removed, 1)
        let remaining = try await storage.count()
        XCTAssertEqual(remaining, 1)
    }

    func testStorageExcludesBackupAndEncryptsModel() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try LocalStorageEngine(directory: directory)
        _ = try await storage.append([.interaction(.itemOpened, item: makeItem("x", artist: "Y"))])
        try await storage.saveEncrypted(Data("model".utf8), as: "model")
        let raw = try Data(contentsOf: directory.appendingPathComponent("model.bin"))
        XCTAssertNotEqual(raw, Data("model".utf8), "Learned model must be sealed at rest")
        let restored = try await storage.loadEncrypted("model")
        XCTAssertEqual(restored, Data("model".utf8))

        let databaseURL = directory.appendingPathComponent("intelligence.sqlite")
        XCTAssertTrue(FileManager.default.fileExists(atPath: databaseURL.path))
        #if os(iOS)
        XCTAssertTrue(
            (try? databaseURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) ?? false,
            "Intelligence database must be excluded from backup"
        )
        #endif
    }
}
