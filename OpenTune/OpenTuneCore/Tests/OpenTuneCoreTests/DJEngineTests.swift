import Foundation
import Testing
@testable import OpenTuneCore

private let djNow = Date(timeIntervalSince1970: 1_760_000_000)

private func djSong(_ id: String, artist: String = "Artist", genre: String? = nil, year: Int? = nil) -> Song {
    Song(videoId: id, title: "Title \(id)", artist: artist, durationText: "3:30", genre: genre, releaseYear: year)
}

private func djSession(_ song: Song, at date: Date, listened: Int64 = 210_000, reason: ListeningSession.EndReason = .finished) -> ListeningSession {
    ListeningSession(song: song, startedAt: date, endedAt: date.addingTimeInterval(210), listenedMs: listened, trackDurationMs: 210_000, endReason: reason)
}

private actor DJFakeCatalog: RecommendationCatalogSource {
    private var active = 0
    private(set) var peak = 0
    private(set) var queries: [String] = []
    private(set) var seeds: [String] = []

    func radio(after song: Song) async throws -> [Song] {
        seeds.append(song.videoId)
        return try await respond(prefix: "radio-\(song.videoId)", including: song)
    }

    func searchSongs(_ query: String) async throws -> [Song] {
        queries.append(query)
        if query == "fails" { throw URLError(.notConnectedToInternet) }
        return try await respond(prefix: "search-\(query)", including: nil)
    }

    private func respond(prefix: String, including seed: Song?) async throws -> [Song] {
        active += 1
        peak = max(peak, active)
        try await Task.sleep(for: .milliseconds(15))
        active -= 1
        var songs = (0..<4).map { djSong("\(prefix)-\($0)", artist: "\(prefix) artist \($0)") }
        songs.append(djSong("shared", artist: "Shared"))
        if let seed { songs.insert(seed, at: 0) }
        return songs
    }
}

@Test func djParsesTheExampleInstructions() throws {
    let energetic = DJIntentParser.parse("Play something energetic")
    #expect(energetic.action == .steer)
    #expect(energetic.mood == .energy)
    #expect(energetic.isFullyRecognized)

    let like = DJIntentParser.parse("More music like this")
    #expect(like.action == .moreLikeThis)
    #expect(like.mood == nil && like.genres.isEmpty && like.terms.isEmpty)

    let unheard = DJIntentParser.parse("Play songs I haven't heard recently")
    #expect(unheard.action == .unheardRecently)
    #expect(unheard.terms.isEmpty)

    let night = DJIntentParser.parse("Give me a late-night mix")
    #expect(night.action == .steer)
    #expect(night.mood == .lateNight)
    #expect(night.terms.isEmpty)

    let latin = DJIntentParser.parse("Switch to Latin music")
    #expect(latin.action == .steer)
    #expect(latin.genres == ["Latin"])
    #expect(latin.mood == nil)
    #expect(latin.terms.isEmpty)

    let different = DJIntentParser.parse("Play something completely different")
    #expect(different.action == .somethingDifferent)
    #expect(different.genres.isEmpty && different.terms.isEmpty)
}

@Test func djFeedbackBlocksSimilarSongsAndDecodesOlderPreferences() throws {
    let disliked = djSong("disliked", artist: "Artist", genre: "Rock")
    var feedback = DJFeedback()
    feedback.lessLike(disliked, now: djNow)

    #expect(feedback.isDisliked(disliked))
    #expect(feedback.isDisliked(djSong("same-artist", artist: "Artist", genre: "Pop")))
    #expect(feedback.isDisliked(djSong("same-genre", artist: "Another Artist", genre: "Rock")))
    #expect(!feedback.isDisliked(djSong("different", artist: "Another Artist", genre: "Pop")))

    feedback.moreLike(disliked, now: djNow.addingTimeInterval(1))
    #expect(!feedback.isDisliked(disliked))

    let legacyData = Data(#"{"likedSongIds":[],"dislikedSongIds":[],"rejectedSongIds":[],"avoidedArtistKeys":[],"updatedAt":0}"#.utf8)
    let legacyFeedback = try JSONDecoder().decode(DJFeedback.self, from: legacyData)
    #expect(legacyFeedback.dislikedArtistKeys.isEmpty)
    #expect(legacyFeedback.dislikedGenreKeys.isEmpty)
}

@Test func djParsesGenresDecadesArtistsAndLeavesUnknownTermsForSearch() throws {
    let rock = DJIntentParser.parse("some 80s rock for the gym")
    #expect(rock.genres == ["Rock"])
    #expect(rock.decade == 1980)
    #expect(rock.mood == .workout)
    #expect(rock.terms.isEmpty)

    let kpop = DJIntentParser.parse("upbeat k-pop please")
    #expect(kpop.genres == ["K-Pop"])
    #expect(kpop.mood == .energy)

    let artist = DJIntentParser.parse("play more Daft Punk and something chill", knownArtists: ["Daft Punk", "Punk"])
    #expect(artist.artists == ["Daft Punk"])
    #expect(artist.genres.isEmpty)
    #expect(artist.mood == .chill)

    let free = DJIntentParser.parse("shoegaze from iceland")
    #expect(free.action == .steer)
    #expect(free.terms == "shoegaze iceland")
    #expect(!free.isFullyRecognized)

    #expect(DJIntentParser.parse("   ").isOpen)
    #expect(DJIntentParser.parse("new jazz I never heard").action == .discover)
    #expect(DJIntentParser.parse("my favorites").action == .familiar)
    #expect(DJIntentParser.decade(from: "90s") == 1990)
    #expect(DJIntentParser.decade(from: "2010s") == 2010)
    #expect(DJIntentParser.decade(from: "10s") == 2010)
    #expect(DJIntentParser.decade(from: "cats") == nil)
}

@Test func djDirectionsDescribeWhatWillActuallyHappen() throws {
    var memory = MusicMemorySnapshot()
    let usual = djSong("u", artist: "Usual Artist", genre: "Pop")
    for index in 0..<5 { memory.record(djSession(usual, at: djNow.addingTimeInterval(-Double(index + 1) * 86_400))) }
    let current = djSong("now", artist: "Current Artist", genre: "Rock")

    let like = DJEngine.direction(for: DJIntentParser.parse("more like this"), current: current, memory: memory)
    #expect(like.seed == current)
    #expect(like.title == "More Like Title now")
    let likePlan = DJEngine.plan(for: like, library: [], memory: memory, now: djNow)
    #expect(likePlan.radioSeeds == [current])
    #expect(likePlan.queries == ["Current Artist similar artists"])

    let orphan = DJEngine.direction(for: DJIntentParser.parse("more like this"), current: nil, memory: memory)
    #expect(orphan.title == "For You")
    #expect(orphan.seed == nil)

    let different = DJEngine.direction(for: DJIntentParser.parse("something completely different"), current: current, memory: memory)
    #expect(different.avoidArtists.contains("usual artist"))
    #expect(different.avoidArtists.contains("current artist"))
    #expect(different.avoidGenres == ["rock"])
    #expect(!different.queries.isEmpty)
    #expect(!different.queries.contains { $0.localizedCaseInsensitiveContains("pop ") || $0.hasPrefix("Pop") })
    let again = DJEngine.direction(for: DJIntentParser.parse("something completely different"), current: current, memory: memory, variation: 1)
    #expect(again.queries != different.queries)

    let unheard = DJEngine.direction(for: DJIntentParser.parse("songs I haven't heard recently"), current: current, memory: memory)
    #expect(!DJEngine.plan(for: unheard, library: [], memory: memory, now: djNow).usesCatalog)

    let discover = DJEngine.plan(for: DJEngine.direction(for: DJIntentParser.parse("something new"), current: nil, memory: memory), library: [], memory: memory, now: djNow)
    #expect(discover.newOnly)
    #expect(discover.radioSeeds == [usual])
    #expect(discover.queries.first == "Usual Artist similar artists")

    let latin = DJEngine.direction(for: DJIntentParser.parse("Switch to Latin music"), current: current, memory: memory)
    #expect(latin.title == "Latin")
    #expect(latin.queries.allSatisfy { $0.contains("Latin") })
    #expect(!latin.usedModel)

    let modelled = DJEngine.direction(
        for: DJIntentParser.parse("shoegaze from iceland"), current: nil, memory: memory,
        modelPlan: DJModelPlan(title: "Icelandic Haze", queries: ["icelandic shoegaze"])
    )
    #expect(modelled.title == "Icelandic Haze")
    #expect(modelled.queries == ["icelandic shoegaze"])
    #expect(modelled.usedModel)
}

@Test func djModelPlanIsOnlyEverASearchPlan() throws {
    let plan = DJModelPlan.parse("""
    TITLE: Rainy Jazz
    QUERY: rainy day jazz
    query 2: "late night piano trio"
    QUERY: rainy day jazz
    Here is a song: Blue in Green
    QUERY:
    """)
    #expect(plan?.title == "Rainy Jazz")
    #expect(plan?.queries == ["rainy day jazz", "late night piano trio"])
    #expect(DJModelPlan.parse("I cannot help with that.") == nil)
    #expect(DJModelPlan.parse("TITLE: Only A Title") == nil)
}

@Test func djLibraryCandidatesHonourTheDirection() throws {
    var memory = MusicMemorySnapshot()
    let old = djSong("old", artist: "Old", genre: "Latin")
    let recent = djSong("recent", artist: "Recent", genre: "Latin")
    let rock = djSong("rock", artist: "Rocker", genre: "Rock", year: 1984)
    for index in 0..<3 {
        memory.record(djSession(old, at: djNow.addingTimeInterval(-Double(40 + index) * 86_400)))
        memory.record(djSession(recent, at: djNow.addingTimeInterval(-Double(index + 1) * 86_400)))
    }
    let library = [old, recent, rock]

    let unheard = DJEngine.direction(for: DJIntentParser.parse("songs I haven't heard recently"), current: nil, memory: memory)
    let unheardIds = DJEngine.libraryCandidates(for: unheard, library: library, memory: memory, now: djNow).map(\.song.videoId)
    #expect(Set(unheardIds) == ["old", "rock"])

    let latin = DJEngine.direction(for: DJIntentParser.parse("switch to latin music"), current: nil, memory: memory)
    #expect(Set(DJEngine.libraryCandidates(for: latin, library: library, memory: memory, now: djNow).map(\.song.videoId)) == ["old", "recent"])

    let eighties = DJEngine.direction(for: DJIntentParser.parse("80s rock"), current: nil, memory: memory)
    #expect(DJEngine.libraryCandidates(for: eighties, library: library, memory: memory, now: djNow).map(\.song.videoId) == ["rock"])

    let discover = DJEngine.direction(for: DJIntentParser.parse("something new"), current: nil, memory: memory)
    #expect(DJEngine.libraryCandidates(for: discover, library: library, memory: memory, now: djNow).isEmpty)
}

@Test func djSelectionIsDiverseExcludesAndExplainsTruthfully() throws {
    var memory = MusicMemorySnapshot()
    let seed = djSong("seed", artist: "Seed Artist")
    let liked = djSong("liked", artist: "Liked Artist")
    memory.record(djSession(liked, at: djNow.addingTimeInterval(-50 * 86_400)))
    memory.setLiked(true, song: liked, at: djNow.addingTimeInterval(-50 * 86_400))
    let disliked = djSong("disliked", artist: "Disliked")
    memory.setFeedback(-1, song: disliked, at: djNow)

    var candidates: [CatalogCandidate] = []
    for index in 0..<6 { candidates.append(CatalogCandidate(song: djSong("same\(index)", artist: "Prolific"), source: .radio(seed: seed), rank: index, poolSize: 12)) }
    for index in 0..<8 { candidates.append(CatalogCandidate(song: djSong("q\(index)", artist: "Query \(index)"), source: .search(query: "indie finds"), rank: index, poolSize: 8)) }
    candidates.append(CatalogCandidate(song: liked, source: .library, rank: 0, poolSize: 1))
    candidates.append(CatalogCandidate(song: disliked, source: .search(query: "indie finds"), rank: 0, poolSize: 8))
    candidates.append(CatalogCandidate(song: djSong("q0", artist: "Query 0"), source: .radio(seed: seed), rank: 0, poolSize: 12))

    let direction = DJEngine.direction(for: DJIntent(), current: nil, memory: memory)
    let plan = DJPlan(queries: ["indie finds"], radioSeeds: [seed], libraryShare: 0.5, newOnly: false)
    let picks = DJEngine.select(
        candidates: candidates, direction: direction, plan: plan, memory: memory, libraryIds: ["liked"], exclude: ["q3"], count: 10, now: djNow, seed: 9
    )

    #expect(picks.count == 10)
    #expect(Set(picks.map(\.id)).count == picks.count)
    #expect(picks.allSatisfy { (0.0...1.0).contains($0.confidence) })
    #expect(!picks.contains { $0.id == "q3" || $0.id == "disliked" })
    #expect(picks.filter { $0.song.artist == "Prolific" }.count == DJEngine.maxPerArtist)
    for pick in picks {
        switch pick.id {
        case "liked":
            #expect(pick.reason.kind == .likedSong)
            #expect(!pick.isNew)
        case let id where id.hasPrefix("same"):
            #expect(pick.reason.kind == .similarToSeed)
            #expect(pick.reason.text == "Similar to Title seed by Seed Artist")
            #expect(pick.isNew)
        default:
            #expect(pick.reason.kind == .foundBySearch)
            #expect(pick.reason.text == "New find for “indie finds”")
        }
    }
    #expect(picks == DJEngine.select(
        candidates: candidates, direction: direction, plan: plan, memory: memory, libraryIds: ["liked"], exclude: ["q3"], count: 10, now: djNow, seed: 9
    ))

    let newOnly = DJEngine.select(
        candidates: candidates, direction: direction, plan: DJPlan(queries: [], radioSeeds: [], libraryShare: 0, newOnly: true),
        memory: memory, libraryIds: ["liked"], count: 30, now: djNow
    )
    #expect(!newOnly.contains { $0.id == "liked" })
    #expect(newOnly.allSatisfy { $0.isNew })

    let unheard = DJEngine.direction(for: DJIntentParser.parse("songs I haven't heard recently"), current: nil, memory: memory)
    let unheardPicks = DJEngine.select(
        candidates: DJEngine.libraryCandidates(for: unheard, library: [liked], memory: memory, now: djNow),
        direction: unheard, plan: DJEngine.plan(for: unheard, library: [liked], memory: memory, now: djNow), memory: memory, libraryIds: ["liked"], now: djNow
    )
    #expect(unheardPicks.map(\.id) == ["liked"])
    #expect(unheardPicks.first?.reason.text == "Not played in 7 weeks")
}

@Test func djPrioritizesUnplayedCandidatesWhenRequested() throws {
    var memory = MusicMemorySnapshot()
    let played = djSong("played", artist: "Played Artist")
    memory.record(djSession(played, at: djNow.addingTimeInterval(-86_400), listened: 210_000, reason: .finished))
    memory.setLiked(true, song: played, at: djNow.addingTimeInterval(-86_400))
    let unheardA = djSong("unheard-a", artist: "Unheard A")
    let unheardB = djSong("unheard-b", artist: "Unheard B")
    let candidates = [played, unheardA, unheardB].enumerated().map {
        CatalogCandidate(song: $0.element, source: .library, rank: $0.offset, poolSize: 3)
    }
    let direction = DJEngine.direction(for: DJIntent(), current: nil, memory: memory)
    let picks = DJEngine.select(
        candidates: candidates, direction: direction,
        plan: DJPlan(queries: [], radioSeeds: [], libraryShare: 1, newOnly: false),
        memory: memory, libraryIds: ["played", "unheard-a", "unheard-b"], count: 2,
        now: djNow, seed: 7, prioritizeUnplayed: true
    )
    #expect(Set(picks.map(\.id)) == ["unheard-a", "unheard-b"])
}

@Test func djSelectionAvoidsArtistsAndAdaptsToSessionSignals() throws {
    let current = djSong("now", artist: "Current Artist", genre: "Rock")
    let direction = DJEngine.direction(for: DJIntentParser.parse("something completely different"), current: current, memory: .empty)
    var candidates = (0..<6).map { CatalogCandidate(song: djSong("jazz\($0)", artist: "Jazz \($0)", genre: "Jazz"), source: .search(query: "Jazz essentials"), rank: $0, poolSize: 8) }
    candidates.append(CatalogCandidate(song: djSong("same", artist: "Current Artist", genre: "Jazz"), source: .search(query: "Jazz essentials"), rank: 6, poolSize: 8))
    candidates.append(CatalogCandidate(song: djSong("rock", artist: "Other", genre: "Rock"), source: .search(query: "Jazz essentials"), rank: 7, poolSize: 8))

    var signals = SessionSignals()
    signals.record(.session(djSession(djSong("x", artist: "Jazz 0"), at: djNow, listened: 2_000, reason: .skippedNext)))
    signals.record(.session(djSession(djSong("y", artist: "Jazz 0"), at: djNow, listened: 2_000, reason: .skippedNext)))
    signals.record(.session(djSession(djSong("jazz1", artist: "Jazz 1"), at: djNow, listened: 2_000, reason: .skippedNext)))

    let plan = DJEngine.plan(for: direction, library: [], memory: .empty, now: djNow)
    let picks = DJEngine.select(candidates: candidates, direction: direction, plan: plan, memory: .empty, signals: signals, after: current, now: djNow)
    #expect(Set(picks.map(\.id)) == ["jazz2", "jazz3", "jazz4", "jazz5"])
}

@Test func djSequencingPrefersTempoCompatibleNeighbours() throws {
    let current = djSong("current", artist: "Current")
    let close = djSong("close", artist: "Close")
    let jump = djSong("jump", artist: "Jump")
    let other = djSong("other", artist: "Other")
    func analysis(_ id: String, bpm: Double) -> TrackAudioAnalysis {
        TrackAudioAnalysis(videoId: id, durationSeconds: 180, tempoBPM: bpm, energy: 0.5)
    }
    let analyses = [
        current.videoId: analysis(current.videoId, bpm: 120),
        close.videoId: analysis(close.videoId, bpm: 122),
        jump.videoId: analysis(jump.videoId, bpm: 175),
        other.videoId: analysis(other.videoId, bpm: 100),
    ]
    let ordered = DJSessionSequencer.order(
        [jump, close, other], after: current, analyses: analyses, mode: .forYou, preferences: .default
    )
    #expect(ordered.first?.videoId == close.videoId)
}

@Test func djPickConfidenceIsAdditiveForStoredSessions() throws {
    let pick = DJPick(
        song: djSong("stored", artist: "Stored"), reason: DJReason(kind: .fromLibrary, text: "From your library"),
        isNew: false, confidence: 0.83
    )
    let encoded = try JSONEncoder().encode(pick)
    let raw = try JSONSerialization.jsonObject(with: encoded)
    var object = try #require(raw as? [String: Any])
    object.removeValue(forKey: "confidence")
    let legacy = try JSONSerialization.data(withJSONObject: object)
    let decoded = try JSONDecoder().decode(DJPick.self, from: legacy)
    #expect(decoded.song.videoId == "stored")
    #expect(decoded.confidence == 0.5)
}

@Test func djEveryListeningModeProducesAGroundedDirection() throws {
    #expect(DJListeningMode.allCases.count == 13)
    let current = djSong("current", artist: "Current", genre: "Rock", year: 1999)
    let intent = DJIntentParser.parse("something energetic")
    for mode in DJListeningMode.allCases {
        let direction = DJEngine.direction(for: intent, current: current, memory: .empty, mode: mode)
        #expect(direction.mode == mode)
        #expect(!direction.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(direction.intent.action == mode.intent(base: intent, preferences: .default).action)
    }
}

@Test func djCatalogResolverBoundsConcurrencyDedupesAndAttributesSources() async {
    let catalog = DJFakeCatalog()
    let seed = djSong("seed", artist: "Seed")
    let candidates = await IntelligenceCatalog.candidates(
        queries: ["one", "ONE", " two ", "three", "four", "fails", ""], radioSeeds: [seed, seed], source: catalog, maxConcurrent: 2
    )
    let peak = await catalog.peak
    let askedQueries = await catalog.queries.sorted()
    let askedSeeds = await catalog.seeds
    #expect(peak <= 2)
    #expect(askedQueries == ["fails", "four", "one", "three", "two"])
    #expect(askedSeeds == ["seed"])
    #expect(Set(candidates.map(\.song.videoId)).count == candidates.count)
    #expect(candidates.count == 5 * 4 + 1)
    #expect(!candidates.contains { $0.song.videoId == "seed" })
    #expect(candidates.first?.source == .radio(seed: seed))
    #expect(candidates.first { $0.song.videoId == "search-two-0" }?.source == .search(query: "two"))
    #expect(candidates.filter { $0.song.videoId == "shared" }.count == 1)
    let nothing = await IntelligenceCatalog.candidates(queries: [], radioSeeds: [], source: catalog)
    #expect(nothing.isEmpty)
}

@Test func djDiscoverRotatesQueriesAndSteerFindsLibrarySeeds() throws {
    var memory = MusicMemorySnapshot()
    for (idx, artist) in ["Artist A", "Artist B", "Artist C", "Artist D"].enumerated() {
        let song = djSong("s\(idx)", artist: artist, genre: idx < 2 ? "Indie" : "Jazz")
        for day in 1...(4 - idx) {
            memory.record(djSession(song, at: djNow.addingTimeInterval(-Double(day) * 86_400)))
        }
    }
    let round0 = DJEngine.searchQueries(for: DJIntent(action: .discover), memory: memory, variation: 0)
    let round1 = DJEngine.searchQueries(for: DJIntent(action: .discover), memory: memory, variation: 1)
    #expect(round0 != round1)
    #expect(round0.first == "Artist A similar artists")

    let rockSong = djSong("r1", artist: "Rock Band", genre: "Rock", year: 1994)
    let jazzSong = djSong("j1", artist: "Jazz Trio", genre: "Jazz", year: 1994)
    let dir = DJEngine.direction(for: DJIntentParser.parse("90s rock"), current: nil, memory: memory)
    let plan = DJEngine.plan(for: dir, library: [jazzSong, rockSong], memory: memory, now: djNow)
    #expect(plan.radioSeeds == [rockSong])
}

@Test func djSelectScoresRelevanceSkipsVariantsAndDedupesCanonical() throws {
    var memory = MusicMemorySnapshot()
    let loyal = djSong("loyal", artist: "Loyal Artist", genre: "Indie")
    let skipped = djSong("skipped", artist: "Skipped Artist", genre: "Indie")
    for day in 1...4 {
        memory.record(djSession(loyal, at: djNow.addingTimeInterval(-Double(day) * 86_400), listened: 210_000, reason: .finished))
    }
    for day in 1...3 {
        memory.record(djSession(skipped, at: djNow.addingTimeInterval(-Double(day) * 3_600), listened: 5_000, reason: .skippedNext))
    }

    let dir = DJEngine.direction(for: DJIntentParser.parse("90s shoegaze"), current: nil, memory: memory)
    let plan = DJPlan(queries: ["90s shoegaze"], radioSeeds: [], libraryShare: 0.4, newOnly: false)

    let exactMatch = Song(videoId: "exact", title: "Lush Wall", artist: "Dreamers", durationText: "3:30", genre: "Shoegaze", releaseYear: 1993)
    let duplicateUpload = Song(videoId: "exact-dup", title: "Lush Wall (Official Audio)", artist: "Dreamers", durationText: "3:30", genre: "Shoegaze", releaseYear: 1993)
    let wrongDecade = Song(videoId: "wrong-dec", title: "Modern Track", artist: "Newcomers", durationText: "3:30", genre: "Shoegaze", releaseYear: 2022)
    let karaoke = Song(videoId: "karaoke", title: "90s Shoegaze (Karaoke Version)", artist: "SingAlong", durationText: "3:30", releaseYear: 1995)

    let candidates = [
        CatalogCandidate(song: karaoke, source: .search(query: "90s shoegaze"), rank: 0, poolSize: 6),
        CatalogCandidate(song: wrongDecade, source: .search(query: "90s shoegaze"), rank: 1, poolSize: 6),
        CatalogCandidate(song: exactMatch, source: .search(query: "90s shoegaze"), rank: 2, poolSize: 6),
        CatalogCandidate(song: duplicateUpload, source: .search(query: "90s shoegaze"), rank: 3, poolSize: 6),
        CatalogCandidate(song: loyal, source: .library, rank: 0, poolSize: 2),
        CatalogCandidate(song: skipped, source: .library, rank: 1, poolSize: 2),
    ]

    let picks = DJEngine.select(
        candidates: candidates, direction: dir, plan: plan, memory: memory,
        libraryIds: ["loyal", "skipped"], count: 6, now: djNow, seed: 42
    )
    let ids = picks.map(\.id)
    #expect(!(ids.contains("exact") && ids.contains("exact-dup")))
    if let exactIdx = ids.firstIndex(of: "exact"), let wrongIdx = ids.firstIndex(of: "wrong-dec") {
        #expect(exactIdx < wrongIdx)
    }
    if let exactIdx = ids.firstIndex(of: "exact"), let karaokeIdx = ids.firstIndex(of: "karaoke") {
        #expect(exactIdx < karaokeIdx)
    }
    if let loyalIdx = ids.firstIndex(of: "loyal"), let skippedIdx = ids.firstIndex(of: "skipped") {
        #expect(loyalIdx < skippedIdx)
    }
}

@Test func djSelectAndSequencerRespectContinuityAndArtistSpacing() throws {
    let anchor = djSong("anchor", artist: "Anchor")
    let matching = djSong("match", artist: "Match Artist")
    let mismatch = djSong("mismatch", artist: "Mismatch Artist")
    let analyses: [String: TrackAudioAnalysis] = [
        "anchor": TrackAudioAnalysis(videoId: "anchor", durationSeconds: 200, tempoBPM: 120, energy: 0.7),
        "match": TrackAudioAnalysis(videoId: "match", durationSeconds: 200, tempoBPM: 122, energy: 0.68),
        "mismatch": TrackAudioAnalysis(videoId: "mismatch", durationSeconds: 200, tempoBPM: 175, energy: 0.2),
    ]

    let dir = DJEngine.direction(for: DJIntentParser.parse("more like this"), current: anchor, memory: .empty)
    let plan = DJPlan(queries: [], radioSeeds: [anchor], libraryShare: 0, newOnly: false)
    let candidates = [
        CatalogCandidate(song: mismatch, source: .radio(seed: anchor), rank: 0, poolSize: 2),
        CatalogCandidate(song: matching, source: .radio(seed: anchor), rank: 1, poolSize: 2),
    ]
    let picks = DJEngine.select(
        candidates: candidates, direction: dir, plan: plan, memory: .empty,
        analyses: analyses, after: anchor, count: 1, now: djNow, seed: 7
    )
    #expect(picks.map(\.id) == ["match"])

    let a1 = djSong("a1", artist: "Artist A")
    let b1 = djSong("b1", artist: "Artist B")
    let c1 = djSong("c1", artist: "Artist C")
    let seqAnalyses: [String: TrackAudioAnalysis] = [
        "a1": TrackAudioAnalysis(videoId: "a1", durationSeconds: 180, tempoBPM: 120, energy: 0.5),
        "b1": TrackAudioAnalysis(videoId: "b1", durationSeconds: 180, tempoBPM: 120, energy: 0.5),
        "c1": TrackAudioAnalysis(videoId: "c1", durationSeconds: 180, tempoBPM: 120, energy: 0.5),
    ]
    let ordered = DJSessionSequencer.order(
        [a1, b1, c1], after: djSong("prev", artist: "Artist A"),
        analyses: seqAnalyses, mode: .forYou, preferences: .default
    )
    #expect(ordered.first?.videoId != "a1")
}

@Test func djAnnouncementCadenceIsEveryFiveCompletedSongs() {
    for completedSongs in 0...15 {
        #expect(DJEngine.shouldAnnounce(afterCompletedSongs: completedSongs) == (completedSongs > 0 && completedSongs.isMultiple(of: 5)))
    }
}
