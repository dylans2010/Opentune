import Foundation
import Testing
@testable import OpenTuneCore

private func song(
    _ id: String,
    artist: String,
    album: String? = nil,
    genre: String? = "Pop",
    explicit: Bool? = false,
    local: Bool = false
) -> Song {
    Song(
        videoId: id,
        title: "Title \(id)",
        artist: artist,
        albumName: album ?? "Album \(artist)",
        isExplicit: explicit,
        localFileName: local ? "\(id).m4a" : nil,
        genre: genre
    )
}

private func makeMemory(plays: [String: (plays: Int, completions: Int, skips: Int, last: TimeInterval)], now: Date) -> MusicMemorySnapshot {
    var snapshot = MusicMemorySnapshot()
    snapshot.totalPlays = plays.values.reduce(0) { $0 + $1.plays }
    for (id, value) in plays {
        snapshot.tracks[id] = TrackMemory(
            song: song(id, artist: "Artist \(id)"),
            plays: value.plays,
            completions: value.completions,
            skips: value.skips,
            firstPlayedAt: now.addingTimeInterval(-90 * 86_400),
            lastPlayedAt: now.addingTimeInterval(-value.last)
        )
    }
    return snapshot
}

private func candidates(_ songs: [Song], memory: MusicMemorySnapshot = .empty, now: Date = Date()) -> [SmartShuffleCandidate] {
    songs.map {
        SmartShuffleCandidate(
            song: $0,
            origin: .context,
            signals: .from($0, memory: memory, now: now)
        )
    }
}

@Suite("Smart Shuffle ranking")
struct SmartShuffleRankingTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)


    @Test func playlistSeedFitRanksMatchingExternalRecommendationsAboveUnrelatedOnes() {
        let seed = song("seed", artist: "Seed Artist", album: "Night Drive", genre: "Phonk")
        let matching = song("match", artist: "Other Artist", album: "Night Signals", genre: "Phonk")
        let unrelated = song("mismatch", artist: "Calm Artist", album: "Morning Piano", genre: "Classical")
        let rankedCandidates = [matching, unrelated].map {
            SmartShuffleCandidate(song: $0, origin: .recommendation, signals: .from($0, memory: .empty, now: now))
        }
        let context = SmartShuffleContext(
            source: .playlist,
            contextArtistKeys: [MusicMemorySnapshot.artistKey(for: seed)],
            contextGenreKeys: [MusicMemorySnapshot.key("Phonk")],
            seedVideoId: seed.videoId,
            seedArtistKey: MusicMemorySnapshot.artistKey(for: seed),
            seedGenreKey: MusicMemorySnapshot.key("Phonk"),
            seedAlbumKey: SmartShuffleContextAnalysis.albumKey(seed.albumName),
            seedTitleTokens: SmartShuffleContextAnalysis.titleTokens(seed.title),
            contextAlbumKeys: Set([SmartShuffleContextAnalysis.albumKey(seed.albumName)].compactMap { $0 }),
            contextTitleTokens: SmartShuffleContextAnalysis.titleTokens(seed.title)
        )
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: seed,
                candidates: rankedCandidates,
                preferences: SmartShufflePreferences(allowExternalDiscovery: true),
                session: .idle,
                context: context,
                now: now,
                seed: 4
            )
        )
        #expect(result.songs.first?.videoId == matching.videoId)
        let scores: [String: Double] = Dictionary(uniqueKeysWithValues: result.ranked.map { ($0.candidate.song.videoId, $0.score.context) })
        #expect((scores[matching.videoId] ?? 0) > (scores[unrelated.videoId] ?? 0))
    }

    @Test func keepsEverySongExactlyOnce() {
        let songs = (0..<40).map { song("s\($0)", artist: "Artist \($0 % 6)") }
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: candidates(songs, now: now),
                preferences: .default,
                session: .idle,
                context: SmartShuffleContext(hour: 12, weekday: 2),
                now: now,
                seed: 42
            )
        )
        #expect(Set(result.songs.map(\.videoId)).count == songs.count)
        #expect(result.songs.count == songs.count)
    }

    @Test func isDeterministicForASeed() {
        let songs = (0..<30).map { song("s\($0)", artist: "Artist \($0 % 5)") }
        let memory = makeMemory(plays: ["s1": (9, 8, 0, 7 * 86_400), "s2": (4, 2, 1, 2 * 86_400)], now: now)
        func run() -> [String] {
            SmartShuffleRankingPipeline.rank(
                SmartShuffleRequest(
                    current: songs[0],
                    candidates: candidates(songs, memory: memory, now: now),
                    preferences: .default,
                    session: .idle,
                    context: SmartShuffleContext(hour: 12, weekday: 2),
                    now: now,
                    seed: 7
                )
            ).songs.map(\.videoId)
        }
        #expect(run() == run())
    }

    @Test func differentSeedsProduceDifferentOrders() {
        let songs = (0..<30).map { song("s\($0)", artist: "Artist \($0 % 5)") }
        func run(seed: UInt64) -> [String] {
            SmartShuffleRankingPipeline.rank(
                SmartShuffleRequest(
                    current: nil,
                    candidates: candidates(songs, now: now),
                    preferences: .default,
                    session: .idle,
                    context: SmartShuffleContext(hour: 12, weekday: 2),
                    now: now,
                    seed: seed
                )
            ).songs.map(\.videoId)
        }
        #expect(run(seed: 1) != run(seed: 999_999))
    }

    @Test func avoidsThreeInARowByOneArtistWhileAlternativesExist() {
        let songs = [
            song("a1", artist: "A"), song("a2", artist: "A"), song("a3", artist: "A"), song("a4", artist: "A"),
            song("b1", artist: "B"), song("c1", artist: "C"), song("d1", artist: "D"), song("e1", artist: "E")
        ]
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: candidates(songs, now: now),
                preferences: SmartShufflePreferences(artistDiversity: 2),
                session: .idle,
                context: SmartShuffleContext(hour: 9, weekday: 1),
                now: now,
                seed: 3
            )
        )
        let artists = result.songs.map(\.artist)
        for index in 2..<artists.count where artists[index] == artists[index - 1] && artists[index] == artists[index - 2] {
            #expect(index >= artists.count - 2)
        }
    }

    @Test func recentlyPlayedSongsAreOrderedAfterFreshOnes() {
        let songs = [song("hot", artist: "A"), song("cold", artist: "B"), song("other", artist: "C")]
        let memory = makeMemory(plays: ["hot": (12, 12, 0, 60)], now: now)
        let prefs = SmartShufflePreferences(repetitionWindow: 12)
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: candidates(songs, memory: memory, now: now),
                preferences: prefs,
                session: .idle,
                context: SmartShuffleContext(hour: 9, weekday: 1),
                now: now,
                seed: 11
            )
        )
        let ids = result.songs.map(\.videoId)
        #expect(ids.first != "hot")
        #expect(ids.contains("hot"))
    }

    @Test func explicitContentIsExcludedWhenRestricted() {
        let songs = [song("clean", artist: "A", explicit: false), song("dirty", artist: "B", explicit: true)]
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: candidates(songs, now: now),
                preferences: SmartShufflePreferences(allowExplicit: false),
                session: .idle,
                context: SmartShuffleContext(),
                now: now,
                seed: 1
            )
        )
        #expect(result.songs.map(\.videoId) == ["clean"])
        #expect(result.excludedCount == 1)
    }

    @Test func offlineExcludesUnavailableRecordings() {
        let songs = [song("local", artist: "A", local: true), song("stream", artist: "B")]
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: candidates(songs, now: now),
                preferences: .default,
                session: .idle,
                context: SmartShuffleContext(isOffline: true),
                now: now,
                seed: 1
            )
        )
        #expect(result.songs.map(\.videoId) == ["local"])
    }

    @Test func externalRecommendationsNeverEnterAPlaylistContext() {
        let contextSongs = [song("p1", artist: "A"), song("p2", artist: "B")]
        var pool = candidates(contextSongs, now: now)
        pool.append(SmartShuffleCandidate(
            song: song("external", artist: "Z"),
            origin: .recommendation,
            signals: SmartShuffleSignals(recommendationScore: 0.99, recommendationConfidence: 1)
        ))
        let context = SmartShuffleContext(
            source: .playlist,
            contextVideoIds: Set(contextSongs.map(\.videoId))
        )
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: pool,
                preferences: SmartShufflePreferences(playlistOnly: true, allowExternalDiscovery: true),
                session: .idle,
                context: context,
                now: now,
                seed: 5
            )
        )
        #expect(!result.songs.contains { $0.videoId == "external" })
    }

    @Test func externalRecommendationsAreAllowedWhenEnabledForLibraryShuffle() {
        let library = [song("l1", artist: "A")]
        var pool = candidates(library, now: now)
        pool.append(SmartShuffleCandidate(
            song: song("external", artist: "Z"),
            origin: .recommendation,
            signals: SmartShuffleSignals(recommendationScore: 0.99, recommendationConfidence: 1)
        ))
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: pool,
                preferences: SmartShufflePreferences(allowExternalDiscovery: true),
                session: .idle,
                context: SmartShuffleContext(source: .library),
                now: now,
                seed: 5
            )
        )
        #expect(result.songs.contains { $0.videoId == "external" })
    }

    @Test func coldStartIsReportedWithoutInventedHistory() {
        let songs = (0..<10).map { song("c\($0)", artist: "Artist \($0 % 3)") }
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: candidates(songs, now: now),
                preferences: .default,
                session: .idle,
                context: SmartShuffleContext(),
                now: now,
                seed: 2
            )
        )
        #expect(result.coldStart)
        #expect(result.ranked.allSatisfy { $0.candidate.signals.historyCount == 0 })
    }

    @Test func audioTermsAreIgnoredWithoutAnalysis() {
        let songs = [song("x", artist: "A")]
        let candidate = SmartShuffleCandidate(song: songs[0], origin: .context, signals: SmartShuffleSignals())
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: [candidate],
                preferences: SmartShufflePreferences(transitionCompatibility: 1),
                session: .idle,
                context: SmartShuffleContext(),
                now: now,
                seed: 1
            )
        )
        #expect(result.ranked[0].score.audio == nil)
        #expect(result.ranked[0].score.transition == nil)
    }

    @Test func duplicateRecordingsCollapseToTheBestOne() {
        let songs = [
            Song(videoId: "one", title: "Same Song", artist: "Artist A", albumName: "Same"),
            Song(videoId: "two", title: "Same Song", artist: "Artist A", albumName: "Same")
        ]
        var pool = candidates(songs, now: now)
        pool[0].signals.memoryPreference = 0.9
        pool[1].signals.memoryPreference = 0.2
        let result = SmartShuffleRankingPipeline.rank(
            SmartShuffleRequest(
                current: nil,
                candidates: pool,
                preferences: .default,
                session: .idle,
                context: SmartShuffleContext(),
                now: now,
                seed: 1
            )
        )
        #expect(result.songs.count == 1)
    }
}

@Suite("Smart Shuffle state")
struct SmartShuffleStateTests {
    @Test func preferencesDecodeAdditively() throws {
        let json = #"{"discovery":0.8}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SmartShufflePreferences.self, from: json)
        #expect(decoded.discovery == 0.8)
        #expect(decoded.repetitionWindow == SmartShufflePreferences.default.repetitionWindow)
    }

    @Test func cloudMergeUnionsAvoidRulesAndKeepsNewestPreferences() {
        let now = Date()
        var older = SmartShufflePortableState(
            preferences: SmartShufflePreferences(discovery: 0.2),
            learned: SmartShuffleLearnedState(avoidedSongIds: ["a"]),
            updatedAt: now.addingTimeInterval(-3600)
        )
        older.learned.exposedRecommendationIds["x"] = now.addingTimeInterval(-600)
        var newer = SmartShufflePortableState(
            preferences: SmartShufflePreferences(discovery: 0.9),
            learned: SmartShuffleLearnedState(avoidedSongIds: ["b"]),
            updatedAt: now
        )
        newer.learned.exposedRecommendationIds["y"] = now.addingTimeInterval(-120)
        let merged = SmartShuffleCloudMerge.merge(local: older, remote: newer)
        #expect(merged.preferences.discovery == 0.9)
        #expect(merged.learned.avoidedSongIds == ["a", "b"])
        #expect(merged.learned.exposedRecommendationIds.keys.sorted() == ["x", "y"])
    }

    @Test func skipRaisesFamiliarityBiasGradually() {
        var session = SmartShuffleSession()
        session.begin(at: Date())
        session.recordSkip(early: true, adaptation: 1)
        #expect(session.familiarityBias > 0)
        #expect(session.familiarityBias < 0.1)
        session.recordCompletion(adaptation: 1)
        #expect(session.familiarityBias < 0.06)
    }

    @Test func queueBuilderPreservesManualEntriesFirst() {
        let manual = [song("m", artist: "M")]
        let generated = [song("g1", artist: "A"), song("g2", artist: "B")]
        let merged = SmartShuffleQueueBuilder.merge(manual: manual, generated: generated)
        #expect(merged.map(\.videoId) == ["m", "g1", "g2"])
    }

    @Test func replaceUpcomingPreservesManualFlagsAndLocalEntries() {
        var queue = QueueState(songs: ["playing", "old"].map { song($0, artist: "A") }, start: 0)
        let replacement = [
            song("manual", artist: "M"),
            song("local", artist: "L", local: true),
            song("generated", artist: "G"),
        ]
        let added = queue.replaceUpcoming(replacement, manualIds: ["manual"])
        #expect(added == 3)
        #expect(queue.upNext.map(\.videoId) == ["manual", "local", "generated"])
        #expect(queue.entries.dropFirst().map(\.isManual) == [true, false, false])
    }

    @Test func replenishNeverDuplicatesExistingSongs() {
        let existing = [song("a", artist: "A")]
        let generated = [song("a", artist: "A"), song("b", artist: "B")]
        #expect(SmartShuffleQueueBuilder.replenish(existing: existing, generated: generated).map(\.videoId) == ["a", "b"])
    }

    @Test func managerFeedbackUpdatesSessionAndPersistsRules() async {
        let manager = await SmartShuffleManager(storage: SmartShuffleStorage(url: nil))
        let target = song("bad", artist: "Avoided")
        await manager.record(.init(kind: .rejected, song: target, at: Date()))
        let learned = await manager.learned
        #expect(learned.avoidedSongIds.contains("bad"))
        #expect(learned.avoidedArtistKeys.isEmpty)
    }

    @Test func managerRanksWithoutBlockingOnCloud() async {
        let manager = await SmartShuffleManager(storage: SmartShuffleStorage(url: nil))
        let songs = (0..<20).map { song("r\($0)", artist: "Artist \($0 % 4)") }
        let result = await manager.rank(
            candidates: candidates(songs),
            current: songs[0],
            context: SmartShuffleContext(hour: 15, weekday: 3),
            memory: .empty,
            seed: 99
        )
        #expect(result.songs.count == songs.count)
        let diagnostics = await manager.diagnosticsSnapshot()
        #expect(diagnostics.queueBuilds == 1)
    }
}
