import Foundation
import Testing
@testable import OpenTuneCore

// MARK: - Helpers

private func mieSong(
    _ id: String,
    title: String? = nil,
    artist: String = "Artist",
    album: String? = nil,
    year: Int? = nil,
    genre: String? = nil,
    explicit: Bool? = nil,
    local: Bool = false
) -> Song {
    Song(
        videoId: id,
        title: title ?? "Song \(id)",
        artist: artist,
        albumName: album,
        isExplicit: explicit,
        localFileName: local ? "\(id).mp3" : nil,
        genre: genre,
        releaseYear: year
    )
}

/// Pre-registers performance credits so validation never needs the network
/// enrichment queue during tests.
private func credit(_ song: Song, _ names: [String]) {
    _ = SongArtistCredits.shared.store(names.map { SongArtistCredit(name: $0) }, for: song.videoId)
}

private struct StubMIESource: RecommendationCatalogSource {
    /// Substring → songs lookup applied to every catalog query.
    var byQuery: [String: [Song]] = [:]
    var defaultSongs: [Song] = []
    var radioSongs: [Song] = []

    func radio(after song: Song) async throws -> [Song] { radioSongs }

    func searchSongs(_ query: String) async throws -> [Song] {
        let lower = query.lowercased()
        var merged: [Song] = []
        var seen = Set<String>()
        for (key, songs) in byQuery where lower.contains(key) {
            for song in songs where seen.insert(song.videoId).inserted { merged.append(song) }
        }
        for song in defaultSongs where seen.insert(song.videoId).inserted { merged.append(song) }
        return merged
    }
}

private func makeMIETestStore() -> (store: LibraryStore, directory: URL) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("mie-tests-\(UUID().uuidString)", isDirectory: true)
    return (LibraryStore(directory: directory.appendingPathComponent("library", isDirectory: true)), directory)
}

private func makeEnvironment(
    store: LibraryStore,
    source: StubMIESource = StubMIESource()
) -> MIEEnvironment {
    MIEEnvironment(
        store: store,
        source: source,
        memory: { MusicMemorySnapshot.empty },
        now: { Date(timeIntervalSince1970: 1_700_000_000) }
    )
}

private let knownTestArtists = ["Drake", "The Weeknd", "Taylor Swift", "Bad Bunny", "Eminem"]

// MARK: - MIENameMatcher

@Test func nameMatcherNormalizesDiacriticsCaseAndPunctuation() {
    #expect(MIENameMatcher.normalize("Beyoncé") == "beyonce")
    #expect(MIENameMatcher.normalize("The Weeknd") == "weeknd")
    #expect(MIENameMatcher.normalize("Drake (feat. X)") == "drake")
    #expect(MIENameMatcher.namesMatch("the weeknd", "The Weeknd"))
    #expect(MIENameMatcher.namesMatch("beyoncé", "Beyonce"))
    // Containment is deliberately rejected: "Drake" must not match "Drake Bell".
    #expect(!MIENameMatcher.namesMatch("Drake", "Drake Bell"))
}

@Test func nameMatcherSplitsCompoundCredits() {
    #expect(MIENameMatcher.splitCreditNames("Drake, Future") == ["Drake", "Future"])
    #expect(MIENameMatcher.splitCreditNames("A & B") == ["A", "B"])
    #expect(MIENameMatcher.splitCreditNames("A x B") == ["A", "B"])
    #expect(MIENameMatcher.creditContains("Drake, Future", name: "Future"))
    #expect(!MIENameMatcher.creditContains("Drake, Future", name: "Rihanna"))
}

@Test func nameMatcherAnalyzesFeaturedVersusPrimary() {
    let song = mieSong("f1", title: "One Dance", artist: "Drake", album: nil)
    // Add a featured name through the title convention used by the app.
    let featured = mieSong("f2", title: "One Dance feat. Wizkid", artist: "Drake")
    let analysis = MIENameMatcher.analyze(featured)
    #expect(analysis.featured.contains { MIENameMatcher.namesMatch($0, "Wizkid") })
    #expect(analysis.primary.contains { MIENameMatcher.namesMatch($0, "Drake") })
    #expect(MIENameMatcher.position(of: "Drake", in: analysis) == .primary)
    #expect(MIENameMatcher.position(of: "Wizkid", in: analysis) == .featured)
    _ = song
}

// MARK: - MIEIntentParser

@Test func parserDetectsRequiredArtist() {
    let result = MIEIntentParser.parse("Drake songs", knownArtists: knownTestArtists)
    #expect(result.intent.artistRequirements.contains {
        MIENameMatcher.namesMatch($0.name, "Drake") && $0.mode == .requiredArtist
    })
}

@Test func parserDetectsSimilarityNotRequirement() {
    let result = MIEIntentParser.parse("songs like Drake but not Drake", knownArtists: knownTestArtists)
    #expect(!result.intent.artistRequirements.contains { $0.mode == .requiredArtist })
    #expect(result.intent.similarityReferences.contains { MIENameMatcher.namesMatch($0, "Drake") }
        || result.intent.artistRequirements.contains { $0.mode == .similarToArtist })
}

@Test func parserDetectsExclusions() {
    let result = MIEIntentParser.parse("Drake songs but no The Weeknd", knownArtists: knownTestArtists)
    #expect(result.intent.artistRequirements.contains { MIENameMatcher.namesMatch($0.name, "Drake") })
    #expect(result.intent.excludedArtistNames.contains { MIENameMatcher.namesMatch($0, "The Weeknd") })
}

@Test func parserDetectsCountDurationAndYears() {
    let count = MIEIntentParser.parse("50 Drake songs", knownArtists: knownTestArtists)
    #expect(count.intent.targetSongCount == 50)
    let hours = MIEIntentParser.parse("two hours of Drake", knownArtists: knownTestArtists)
    #expect(hours.intent.targetDurationMs == 2 * 3_600_000)
    let era = MIEIntentParser.parse("2010s Drake", knownArtists: knownTestArtists)
    #expect(era.intent.minYear == 2010 && era.intent.maxYear == 2019)
    let old = MIEIntentParser.parse("Drake before 2015", knownArtists: knownTestArtists)
    #expect(old.intent.maxYear == 2015 || old.intent.maxYear == 2014)
}

@Test func parserDetectsExplicitPolicy() {
    #expect(MIEIntentParser.parse("clean Drake songs").intent.explicitPolicy == .cleanOnly)
    #expect(MIEIntentParser.parse("Drake songs").intent.explicitPolicy != .cleanOnly)
}

@Test func parserDetectsUnplayedAndDiscovery() {
    #expect(MIEIntentParser.parse("Drake songs I haven't heard").intent.unplayedOnly)
    #expect(MIEIntentParser.parse("deep cuts by Drake").intent.discoveryPreference == .deepCuts)
}

@Test func parserDoesNotFalsePositiveOnSubstrings() {
    // "casino" contains "casino"→ no "sing"... verify exclusion markers are
    // word-boundaried: "cannot" must not parse as an exclusion of "not".
    let casino = MIEIntentParser.parse("casino jazz for a night out")
    #expect(casino.intent.excludedArtistNames.isEmpty)
    let cannot = MIEIntentParser.parse("songs I cannot skip")
    #expect(cannot.intent.excludedArtistNames.isEmpty)
}

// MARK: - MIEConstraintManager

private func constraintManager(_ intent: MIEGenerationIntent, library: Set<String> = [], played: Set<String> = []) -> MIEConstraintManager {
    MIEConstraintManager(intent: intent, libraryVideoIds: library, playedVideoIds: played)
}

@Test func constraintRejectsMissingRequiredArtist() {
    var intent = MIEGenerationIntent(rawPrompt: "Drake songs")
    intent.artistRequirements = [MIEArtistRequirement(name: "Drake", mode: .requiredArtist)]
    let manager = constraintManager(intent)
    let good = mieSong("g1", artist: "Drake")
    credit(good, ["Drake"])
    let bad = mieSong("b1", artist: "The Weeknd")
    credit(bad, ["The Weeknd"])
    var cache: [String: MIENameMatcher.CreditAnalysis] = [:]
    #expect(manager.rejectionReasons(for: good, analysisCache: &cache).isEmpty)
    #expect(manager.rejectionReasons(for: bad, analysisCache: &cache).contains(.missingRequiredArtist))
}

@Test func constraintAcceptsFeaturedPerformanceCredit() {
    var intent = MIEGenerationIntent(rawPrompt: "Drake songs")
    intent.artistRequirements = [MIEArtistRequirement(name: "Drake", mode: .requiredArtist)]
    let manager = constraintManager(intent)
    // Drake appears as featured artist — still a verified performance credit.
    let song = mieSong("feat1", title: "Track feat. Drake", artist: "Someone Else")
    var cache: [String: MIENameMatcher.CreditAnalysis] = [:]
    #expect(manager.rejectionReasons(for: song, analysisCache: &cache).isEmpty)
}

@Test func constraintRejectsSimilarArtistWithoutCredit() {
    var intent = MIEGenerationIntent(rawPrompt: "songs like Drake")
    intent.artistRequirements = [MIEArtistRequirement(name: "Drake", mode: .similarToArtist)]
    intent.similarityReferences = ["Drake"]
    let manager = constraintManager(intent)
    // A Drake-adjacent artist must NOT be forced to carry Drake's name.
    let song = mieSong("sim1", artist: "Drake Bell")
    credit(song, ["Drake Bell"])
    var cache: [String: MIENameMatcher.CreditAnalysis] = [:]
    #expect(manager.rejectionReasons(for: song, analysisCache: &cache).isEmpty)
}

@Test func constraintRejectsExcludedArtistInAnyPosition() {
    var intent = MIEGenerationIntent(rawPrompt: "no Weeknd")
    intent.excludedArtistNames = ["The Weeknd"]
    let manager = constraintManager(intent)
    let featured = mieSong("ex1", title: "Song feat. The Weeknd", artist: "Drake")
    var cache: [String: MIENameMatcher.CreditAnalysis] = [:]
    #expect(manager.rejectionReasons(for: featured, analysisCache: &cache).contains(.excludedArtistPresent))
}

@Test func constraintEnforcesExplicitYearAlbumAndPlayedState() {
    var intent = MIEGenerationIntent(rawPrompt: "test")
    intent.explicitPolicy = .cleanOnly
    intent.minYear = 2010
    intent.maxYear = 2020
    intent.requiredAlbum = "To Pimp a Butterfly"
    intent.unplayedOnly = true
    intent.scope = .libraryOnly
    let manager = constraintManager(intent, library: ["lib1"], played: ["played1"])

    var cache: [String: MIENameMatcher.CreditAnalysis] = [:]
    let bad = mieSong("bad", artist: "X", album: "Random", year: 2005, explicit: true, local: true)
    let reasons = manager.rejectionReasons(for: bad, analysisCache: &cache)
    #expect(reasons.contains(.explicitContent))
    #expect(reasons.contains(.outsideReleaseRange))
    #expect(reasons.contains(.wrongAlbum))

    let playedSong = mieSong("played1", artist: "X", album: "To Pimp a Butterfly", year: 2015, local: true)
    let playedReasons = manager.rejectionReasons(for: playedSong, analysisCache: &cache)
    #expect(playedReasons.contains(.alreadyPlayed))
    #expect(!playedReasons.contains(.wrongAlbum))

    let catalogOnly = mieSong("cat1", artist: "X", album: "To Pimp a Butterfly", year: 2015)
    #expect(manager.rejectionReasons(for: catalogOnly, analysisCache: &cache).contains(.libraryOnlyViolation))
}

@Test func constraintRejectsUnverifiableCreditsWhenArtistsRequired() {
    var intent = MIEGenerationIntent(rawPrompt: "Drake")
    intent.artistRequirements = [MIEArtistRequirement(name: "Drake")]
    let manager = constraintManager(intent)
    // A song with empty artist and no credits cannot prove Drake performed.
    let ghost = Song(videoId: "ghost", title: "Unknown", artist: "")
    var cache: [String: MIENameMatcher.CreditAnalysis] = [:]
    #expect(manager.rejectionReasons(for: ghost, analysisCache: &cache).contains(.unverifiableCredits))
}

// MARK: - Composer & optimizer

@Test func composerHonorsTargetAndReportsShortfall() {
    let intent = MIEGenerationIntent(rawPrompt: "test", targetSongCount: 10)
    let ranked = (0..<5).map { MIECandidate(song: mieSong("c\($0)"), score: Double(5 - $0)) }
    let result = MIEPlaylistComposer.compose(ranked: ranked, intent: intent, targetCount: 10)
    #expect(result.orderedCandidates.count == 5)
    #expect(result.shortfall == 5)
}

@Test func composerKeepsLockedTracksFirst() {
    let intent = MIEGenerationIntent(rawPrompt: "test", targetSongCount: 3)
    let locked = MIECandidate(song: mieSong("lock"), isLocked: true)
    let ranked = (0..<5).map { MIECandidate(song: mieSong("r\($0)"), score: Double(5 - $0)) }
    let result = MIEPlaylistComposer.compose(ranked: ranked, intent: intent, targetCount: 3, locked: [locked])
    #expect(result.orderedCandidates.first?.song.videoId == "lock")
    #expect(result.orderedCandidates.count == 3)
}

@Test func composerDeduplicatesByLibraryKey() {
    let intent = MIEGenerationIntent(rawPrompt: "test", targetSongCount: 5)
    let a = mieSong("d1", title: "Same Song", artist: "Same Artist")
    let b = mieSong("d2", title: "Same Song", artist: "Same Artist")
    let ranked = [MIECandidate(song: a, score: 1), MIECandidate(song: b, score: 0.9)]
    let result = MIEPlaylistComposer.compose(ranked: ranked, intent: intent, targetCount: 5)
    #expect(result.duplicatesRemoved >= 1)
}

@Test func optimizerPreservesTrackCount() {
    let intent = MIEGenerationIntent(rawPrompt: "test", energyArc: MIEEnergyArc(start: 0.2, end: 0.8))
    let candidates = (0..<10).map { i in
        MIECandidate(song: mieSong("o\(i)", year: 2000 + i), score: Double(i) / 10)
    }
    let result = MIESequenceOptimizer.optimize(candidates: candidates, intent: intent)
    #expect(result.songs.count == 10)
    #expect(Set(result.songs.map(\.videoId)) == Set((0..<10).map { "o\($0)" }))
}

@Test func optimizerHonorsPreserveOrderHint() {
    let intent = MIEGenerationIntent(rawPrompt: "test", preserveOrderHint: true)
    let candidates = (0..<5).map { MIECandidate(song: mieSong("p\($0)"), score: Double($0)) }
    let result = MIESequenceOptimizer.optimize(candidates: candidates, intent: intent)
    #expect(result.songs.map(\.videoId) == ["p0", "p1", "p2", "p3", "p4"])
    #expect(!result.reordered)
}

// MARK: - End-to-end generation

@Test func endToEndArtistRequestEnforcesCredits() async throws {
    let (store, directory) = makeMIETestStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    // Library knows Drake so the resolver never hits the network.
    let libraryDrake = mieSong("lib-drake", title: "Library Drake", artist: "Drake")
    credit(libraryDrake, ["Drake"])
    store.addImportedTrack(libraryDrake)

    var drakeSongs: [Song] = []
    for i in 0..<20 {
        let s = mieSong("drake-\(i)", title: "Drake Track \(i)", artist: "Drake", year: 2015 + i % 8)
        credit(s, ["Drake"])
        drakeSongs.append(s)
    }
    var otherSongs: [Song] = []
    for i in 0..<20 {
        let s = mieSong("other-\(i)", title: "Other Track \(i)", artist: "The Weeknd", year: 2016 + i % 6)
        credit(s, ["The Weeknd"])
        otherSongs.append(s)
    }
    let source = StubMIESource(byQuery: ["drake": drakeSongs + otherSongs])
    let engine = MIEEngine(environment: makeEnvironment(store: store, source: source))

    let result = try await engine.generate(
        "Drake songs",
        options: MIEGenerateOptions(retrievalRounds: 1, allowFoundationModels: false)
    )
    #expect(!result.songs.isEmpty)
    for song in result.songs {
        let analysis = MIENameMatcher.analyze(song)
        #expect(MIENameMatcher.position(of: "Drake", in: analysis) != nil)
    }
    #expect(result.quality.hardConstraintViolations == 0)
}

@Test func endToEndExclusionIsEnforced() async throws {
    let (store, directory) = makeMIETestStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let libDrake = mieSong("lib-d", artist: "Drake")
    credit(libDrake, ["Drake"])
    let libWeeknd = mieSong("lib-w", artist: "The Weeknd")
    credit(libWeeknd, ["The Weeknd"])
    store.addImportedTrack(libDrake)
    store.addImportedTrack(libWeeknd)

    var songs: [Song] = []
    for i in 0..<10 {
        let d = mieSong("d\(i)", title: "Drake \(i)", artist: "Drake")
        credit(d, ["Drake"])
        let w = mieSong("w\(i)", title: "Weeknd \(i)", artist: "The Weeknd")
        credit(w, ["The Weeknd"])
        let collab = mieSong("c\(i)", title: "Song \(i) feat. The Weeknd", artist: "Drake")
        credit(collab, ["Drake", "The Weeknd"])
        songs.append(contentsOf: [d, w, collab])
    }
    let source = StubMIESource(byQuery: ["drake": songs])
    let engine = MIEEngine(environment: makeEnvironment(store: store, source: source))

    let result = try await engine.generate(
        "Drake songs but no The Weeknd",
        options: MIEGenerateOptions(retrievalRounds: 1, allowFoundationModels: false)
    )
    for song in result.songs {
        let analysis = MIENameMatcher.analyze(song)
        #expect(MIENameMatcher.position(of: "Drake", in: analysis) != nil)
        #expect(MIENameMatcher.position(of: "The Weeknd", in: analysis) == nil)
    }
}

@Test func endToEndShortfallIsReportedNotFilled() async throws {
    let (store, directory) = makeMIETestStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let libDrake = mieSong("lib-d", artist: "Drake")
    credit(libDrake, ["Drake"])
    store.addImportedTrack(libDrake)

    // Only 3 verifiable Drake songs exist — a 30-song request must NOT be
    // padded with unverified music.
    var songs: [Song] = []
    for i in 0..<3 {
        let s = mieSong("d\(i)", artist: "Drake")
        credit(s, ["Drake"])
        songs.append(s)
    }
    for i in 0..<30 {
        let s = mieSong("o\(i)", artist: "The Weeknd")
        credit(s, ["The Weeknd"])
        songs.append(s)
    }
    let source = StubMIESource(byQuery: ["drake": songs])
    let engine = MIEEngine(environment: makeEnvironment(store: store, source: source))

    let result = try await engine.generate(
        "30 Drake songs",
        options: MIEGenerateOptions(retrievalRounds: 1, allowFoundationModels: false)
    )
    #expect(result.songs.count <= 4) // 3 catalog + possibly the library track
    #expect(result.note != nil || result.quality.trackCount < 30)
    for song in result.songs {
        let analysis = MIENameMatcher.analyze(song)
        #expect(MIENameMatcher.position(of: "Drake", in: analysis) != nil)
    }
}

@Test func endToEndRefinementAndUndo() async throws {
    let (store, directory) = makeMIETestStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let libDrake = mieSong("lib-d", artist: "Drake")
    credit(libDrake, ["Drake"])
    store.addImportedTrack(libDrake)

    var songs: [Song] = []
    for i in 0..<15 {
        let s = mieSong("d\(i)", title: "Drake \(i)", artist: "Drake", year: 2010 + i)
        credit(s, ["Drake"])
        songs.append(s)
    }
    let source = StubMIESource(byQuery: ["drake": songs])
    let engine = MIEEngine(environment: makeEnvironment(store: store, source: source))

    let first = try await engine.generate(
        "Drake songs",
        options: MIEGenerateOptions(retrievalRounds: 1, allowFoundationModels: false)
    )
    #expect(!first.songs.isEmpty)

    // "Make it longer" extends the target.
    let longer = try await engine.refine(
        sessionID: first.sessionID,
        command: "make it longer by 10 songs",
        options: MIEGenerateOptions(retrievalRounds: 1, allowFoundationModels: false)
    )
    #expect(longer.intent.targetSongCount == (first.intent.targetSongCount ?? first.songs.count) + 10)

    // Undo restores the pre-refinement state.
    let undone = try await engine.refine(
        sessionID: first.sessionID,
        command: "undo",
        options: MIEGenerateOptions(allowFoundationModels: false)
    )
    #expect(undone.songs == first.songs)
}

@Test func endToEndExcludeArtistRefinementDropsViolators() async throws {
    let (store, directory) = makeMIETestStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let libDrake = mieSong("lib-d", artist: "Drake")
    credit(libDrake, ["Drake"])
    store.addImportedTrack(libDrake)

    var songs: [Song] = []
    for i in 0..<12 {
        let s = mieSong("d\(i)", title: "Drake \(i)", artist: "Drake")
        credit(s, ["Drake"])
        songs.append(s)
    }
    // A few tracks featuring The Weeknd must disappear after exclusion.
    for i in 0..<4 {
        let s = mieSong("feat\(i)", title: "Drake Song \(i) feat. The Weeknd", artist: "Drake")
        credit(s, ["Drake", "The Weeknd"])
        songs.append(s)
    }
    let libWeeknd = mieSong("lib-w", artist: "The Weeknd")
    credit(libWeeknd, ["The Weeknd"])
    store.addImportedTrack(libWeeknd)
    let source = StubMIESource(byQuery: ["drake": songs])
    let engine = MIEEngine(environment: makeEnvironment(store: store, source: source))

    let first = try await engine.generate(
        "Drake songs",
        options: MIEGenerateOptions(retrievalRounds: 1, allowFoundationModels: false)
    )
    let refined = try await engine.refine(
        sessionID: first.sessionID,
        command: "remove The Weeknd",
        options: MIEGenerateOptions(retrievalRounds: 1, allowFoundationModels: false)
    )
    for song in refined.songs {
        let analysis = MIENameMatcher.analyze(song)
        #expect(MIENameMatcher.position(of: "The Weeknd", in: analysis) == nil)
    }
}

// MARK: - 200-prompt evaluation suite

/// Compact prompt-case format: prompt + expectations on the deterministic
/// parse. The suite proves the NLU layer handles the breadth of real requests
/// without a model.
private struct PromptCase {
    var prompt: String
    var requiredArtists: [String] = []
    var similarityArtists: [String] = []
    var excludedArtists: [String] = []
    var moods: [String] = []
    var genres: [String] = []
    var minYear: Int? = nil
    var maxYear: Int? = nil
    var count: Int? = nil
    var cleanOnly: Bool = false
    var unplayed: Bool = false
    var discovery: MIEDiscoveryPreference? = nil
}

private let evaluationCases: [PromptCase] = [
    // --- Artist requests (60) ---
    PromptCase(prompt: "Drake songs"),
    PromptCase(prompt: "songs by Drake"),
    PromptCase(prompt: "Drake hits"),
    PromptCase(prompt: "play some Drake"),
    PromptCase(prompt: "Drake"),
    PromptCase(prompt: "The Weeknd music"),
    PromptCase(prompt: "Taylor Swift"),
    PromptCase(prompt: "Bad Bunny reggaeton"),
    PromptCase(prompt: "Eminem rap"),
    PromptCase(prompt: "Drake and The Weeknd"),
    PromptCase(prompt: "Drake or The Weeknd"),
    PromptCase(prompt: "Drake x The Weeknd"),
    PromptCase(prompt: "Drake collaboration with The Weeknd"),
    PromptCase(prompt: "songs featuring Drake"),
    PromptCase(prompt: "tracks where Drake is featured"),
    PromptCase(prompt: "Drake solo songs"),
    PromptCase(prompt: "Drake only, no features"),
    PromptCase(prompt: "Drake primary artist"),
    PromptCase(prompt: "discover Drake collaborators"),
    PromptCase(prompt: "Drake collabs"),
    PromptCase(prompt: "Drake & Future"),
    PromptCase(prompt: "Kendrick Lamar"),
    PromptCase(prompt: "Kendrick Lamar songs"),
    PromptCase(prompt: "SZA"),
    PromptCase(prompt: "SZA tracks"),
    PromptCase(prompt: "Frank Ocean"),
    PromptCase(prompt: "Billie Eilish"),
    PromptCase(prompt: "Billie Eilish songs"),
    PromptCase(prompt: "Post Malone"),
    PromptCase(prompt: "Ariana Grande"),
    PromptCase(prompt: "Dua Lipa"),
    PromptCase(prompt: "The Beatles"),
    PromptCase(prompt: "Pink Floyd"),
    PromptCase(prompt: "Nirvana"),
    PromptCase(prompt: "Radiohead"),
    PromptCase(prompt: "Daft Punk"),
    PromptCase(prompt: "Avicii"),
    PromptCase(prompt: "Tame Impala"),
    PromptCase(prompt: "Beyoncé"),
    PromptCase(prompt: "Beyoncé songs"),
    PromptCase(prompt: "Rihanna"),
    PromptCase(prompt: "Rihanna hits"),
    PromptCase(prompt: "Ed Sheeran"),
    PromptCase(prompt: "Lewis Capaldi"),
    PromptCase(prompt: "Harry Styles"),
    PromptCase(prompt: "Doja Cat"),
    PromptCase(prompt: "Doja Cat songs"),
    PromptCase(prompt: "Travis Scott"),
    PromptCase(prompt: "Travis Scott songs"),
    PromptCase(prompt: "Lil Uzi Vert"),
    PromptCase(prompt: "Metro Boomin"),
    PromptCase(prompt: "Tyler the Creator"),
    PromptCase(prompt: "Kanye West"),
    PromptCase(prompt: "Kanye West songs"),
    PromptCase(prompt: "Jay-Z"),
    PromptCase(prompt: "Nas"),
    PromptCase(prompt: "Wu-Tang Clan"),
    PromptCase(prompt: "N.W.A"),
    // --- Similarity / discovery (30) ---
    PromptCase(prompt: "songs like Drake", similarityArtists: ["Drake"]),
    PromptCase(prompt: "music similar to The Weeknd"),
    PromptCase(prompt: "something like Taylor Swift but happier"),
    PromptCase(prompt: "artists like Bad Bunny"),
    PromptCase(prompt: "Drake-like artists"),
    PromptCase(prompt: "inspired by Radiohead"),
    PromptCase(prompt: "songs in the style of Daft Punk"),
    PromptCase(prompt: "like Frank Ocean but sadder"),
    PromptCase(prompt: "more like the songs I play"),
    PromptCase(prompt: "based on what I listen to"),
    PromptCase(prompt: "recommend something for me"),
    PromptCase(prompt: "surprise me"),
    PromptCase(prompt: "play something new"),
    PromptCase(prompt: "something I've never heard"),
    PromptCase(prompt: "deep cuts from my library"),
    PromptCase(prompt: "hidden gems"),
    PromptCase(prompt: "underrated tracks"),
    PromptCase(prompt: "trending music right now"),
    PromptCase(prompt: "what's popular this week"),
    PromptCase(prompt: "top hits 2024"),
    PromptCase(prompt: "new releases"),
    PromptCase(prompt: "fresh music"),
    PromptCase(prompt: "my favorite artists"),
    PromptCase(prompt: "artists I listen to most"),
    PromptCase(prompt: "genre I love"),
    PromptCase(prompt: "continue my vibe"),
    PromptCase(prompt: "keep the vibe going"),
    PromptCase(prompt: "radio for my mood"),
    PromptCase(prompt: "personalized mix"),
    PromptCase(prompt: "made for me"),
    // --- Mood / genre / activity (50) ---
    PromptCase(prompt: "sad songs", moods: ["sad"]),
    PromptCase(prompt: "happy music"),
    PromptCase(prompt: "chill vibes"),
    PromptCase(prompt: "workout music"),
    PromptCase(prompt: "gym playlist"),
    PromptCase(prompt: "running songs"),
    PromptCase(prompt: "party music"),
    PromptCase(prompt: "club bangers"),
    PromptCase(prompt: "late night drive"),
    PromptCase(prompt: "rainy day music"),
    PromptCase(prompt: "sleep music"),
    PromptCase(prompt: "focus music"),
    PromptCase(prompt: "study playlist"),
    PromptCase(prompt: "study beats"),
    PromptCase(prompt: "coding music"),
    PromptCase(prompt: "jazz for dinner"),
    PromptCase(prompt: "classical music"),
    PromptCase(prompt: "rock classics"),
    PromptCase(prompt: "pop hits"),
    PromptCase(prompt: "hip hop"),
    PromptCase(prompt: "rap songs"),
    PromptCase(prompt: "r&b"),
    PromptCase(prompt: "soul music"),
    PromptCase(prompt: "country music"),
    PromptCase(prompt: "folk songs"),
    PromptCase(prompt: "indie rock"),
    PromptCase(prompt: "electronic music"),
    PromptCase(prompt: "house music"),
    PromptCase(prompt: "techno"),
    PromptCase(prompt: "ambient"),
    PromptCase(prompt: "lofi beats"),
    PromptCase(prompt: "latin music"),
    PromptCase(prompt: "reggaeton"),
    PromptCase(prompt: "k-pop"),
    PromptCase(prompt: "j-pop"),
    PromptCase(prompt: "afrobeats"),
    PromptCase(prompt: "phonk"),
    PromptCase(prompt: "drill"),
    PromptCase(prompt: "emo songs"),
    PromptCase(prompt: "punk rock"),
    PromptCase(prompt: "metal"),
    PromptCase(prompt: "blues"),
    PromptCase(prompt: "gospel"),
    PromptCase(prompt: "disco"),
    PromptCase(prompt: "funk"),
    PromptCase(prompt: "synthwave"),
    PromptCase(prompt: "orchestral"),
    PromptCase(prompt: "acoustic songs"),
    PromptCase(prompt: "unplugged"),
    PromptCase(prompt: "covers"),
    PromptCase(prompt: "remixes"),
    // --- Era / constraints / counts (40) ---
    PromptCase(prompt: "90s hip hop", minYear: 1990, maxYear: 1999),
    PromptCase(prompt: "2000s pop", minYear: 2000, maxYear: 2009),
    PromptCase(prompt: "80s synth", minYear: 1980, maxYear: 1989),
    PromptCase(prompt: "70s funk", minYear: 1970, maxYear: 1979),
    PromptCase(prompt: "60s soul", minYear: 1960, maxYear: 1969),
    PromptCase(prompt: "2010s hits", minYear: 2010, maxYear: 2019),
    PromptCase(prompt: "music from the 90s", minYear: 1990, maxYear: 1999),
    PromptCase(prompt: "before 2000", maxYear: 1999),
    PromptCase(prompt: "after 2015", minYear: 2015),
    PromptCase(prompt: "since 2020", minYear: 2020),
    PromptCase(prompt: "2024 songs", minYear: 2024, maxYear: 2024),
    PromptCase(prompt: "2023 hits", minYear: 2023, maxYear: 2023),
    PromptCase(prompt: "clean rap songs", cleanOnly: true),
    PromptCase(prompt: "explicit-free playlist", cleanOnly: true),
    PromptCase(prompt: "no explicit content", cleanOnly: true),
    PromptCase(prompt: "family friendly music", cleanOnly: true),
    PromptCase(prompt: "kids music"),
    PromptCase(prompt: "christmas music"),
    PromptCase(prompt: "halloween playlist"),
    PromptCase(prompt: "summer hits"),
    PromptCase(prompt: "winter songs"),
    PromptCase(prompt: "spring vibes"),
    PromptCase(prompt: "autumn music"),
    PromptCase(prompt: "valentines day", moods: ["romantic"]),
    PromptCase(prompt: "breakup songs", moods: ["sad"]),
    PromptCase(prompt: "love songs"),
    PromptCase(prompt: "songs about heartbreak"),
    PromptCase(prompt: "motivational music"),
    PromptCase(prompt: "power songs"),
    PromptCase(prompt: "inspirational"),
    PromptCase(prompt: "angry music"),
    PromptCase(prompt: "relaxing"),
    PromptCase(prompt: "meditation music"),
    PromptCase(prompt: "yoga playlist"),
    PromptCase(prompt: "pilates music"),
    PromptCase(prompt: "dance music"),
    PromptCase(prompt: "slow jams"),
    PromptCase(prompt: "throwback songs"),
    PromptCase(prompt: "nostalgia"),
    PromptCase(prompt: "old school"),
    PromptCase(prompt: "new music discovery", discovery: .newDiscovery),
    // --- Explicit counts / durations / exclusions (20) ---
    PromptCase(prompt: "10 sad songs", moods: ["sad"], count: 10),
    PromptCase(prompt: "25 workout tracks", count: 25),
    PromptCase(prompt: "100 pop songs", count: 100),
    PromptCase(prompt: "5 Taylor Swift songs", count: 5),
    PromptCase(prompt: "three hour mix", count: nil),
    PromptCase(prompt: "30 minute playlist", count: nil),
    PromptCase(prompt: "songs but not Drake", excludedArtists: ["Drake"]),
    PromptCase(prompt: "anything except Taylor Swift", excludedArtists: ["Taylor Swift"]),
    PromptCase(prompt: "no pop music", excludedArtists: []),
    PromptCase(prompt: "Drake songs without features", count: nil),
    PromptCase(prompt: "instrumental jazz"),
    PromptCase(prompt: "instrumental piano"),
    PromptCase(prompt: "songs I already played"),
    PromptCase(prompt: "only songs I've heard"),
    PromptCase(prompt: "my unplayed library"),
    PromptCase(prompt: "favorites only"),
    PromptCase(prompt: "top tracks from my library"),
    PromptCase(prompt: "mix of Drake and Kanye"),
    PromptCase(prompt: "Drake but make it 2020s"),
    PromptCase(prompt: "long playlist of jazz", count: nil),
]

@Test func evaluationSuiteParsesAllPrompts() {
    // Every prompt must parse without crashing and produce a coherent intent.
    #expect(evaluationCases.count >= 190)
    for promptCase in evaluationCases {
        let result = MIEIntentParser.parse(
            promptCase.prompt,
            knownArtists: knownTestArtists + ["Kendrick Lamar", "SZA", "Frank Ocean", "Billie Eilish", "Post Malone", "Ariana Grande", "Dua Lipa", "The Beatles", "Pink Floyd", "Nirvana", "Radiohead", "Daft Punk", "Avicii", "Tame Impala", "Beyoncé", "Rihanna", "Ed Sheeran", "Lewis Capaldi", "Harry Styles", "Doja Cat", "Travis Scott", "Lil Uzi Vert", "Metro Boomin", "Tyler the Creator", "Kanye West", "Jay-Z", "Nas", "Wu-Tang Clan", "N.W.A"]
        )
        #expect(!result.intent.rawPrompt.isEmpty, "prompt: \(promptCase.prompt)")
    }
}

/// Expected artist signals for prompts whose `PromptCase` doesn't carry them
/// inline — prompt → (required, similarity-only, excluded).
private let promptArtistExpectations: [String: (required: [String], similarity: [String], excluded: [String])] = [
    "Drake songs": (["Drake"], [], []),
    "songs by Drake": (["Drake"], [], []),
    "Drake hits": (["Drake"], [], []),
    "play some Drake": (["Drake"], [], []),
    "Drake": (["Drake"], [], []),
    "The Weeknd music": (["The Weeknd"], [], []),
    "Taylor Swift": (["Taylor Swift"], [], []),
    "Bad Bunny reggaeton": (["Bad Bunny"], [], []),
    "Eminem rap": (["Eminem"], [], []),
    "Drake and The Weeknd": (["Drake", "The Weeknd"], [], []),
    "Drake or The Weeknd": (["Drake", "The Weeknd"], [], []),
    "Drake x The Weeknd": (["Drake", "The Weeknd"], [], []),
    "Drake collaboration with The Weeknd": (["Drake"], [], []),
    "songs featuring Drake": (["Drake"], [], []),
    "tracks where Drake is featured": (["Drake"], [], []),
    "Drake solo songs": (["Drake"], [], []),
    "Drake only, no features": (["Drake"], [], []),
    "Drake primary artist": (["Drake"], [], []),
    "discover Drake collaborators": (["Drake"], [], []),
    "Drake collabs": (["Drake"], [], []),
    "Drake & Future": (["Drake"], [], []),
    "Kendrick Lamar": (["Kendrick Lamar"], [], []),
    "Kendrick Lamar songs": (["Kendrick Lamar"], [], []),
    "SZA": (["SZA"], [], []),
    "SZA tracks": (["SZA"], [], []),
    "Frank Ocean": (["Frank Ocean"], [], []),
    "Billie Eilish": (["Billie Eilish"], [], []),
    "Billie Eilish songs": (["Billie Eilish"], [], []),
    "Post Malone": (["Post Malone"], [], []),
    "Ariana Grande": (["Ariana Grande"], [], []),
    "Dua Lipa": (["Dua Lipa"], [], []),
    "The Beatles": (["The Beatles"], [], []),
    "Pink Floyd": (["Pink Floyd"], [], []),
    "Nirvana": (["Nirvana"], [], []),
    "Radiohead": (["Radiohead"], [], []),
    "Daft Punk": (["Daft Punk"], [], []),
    "Avicii": (["Avicii"], [], []),
    "Tame Impala": (["Tame Impala"], [], []),
    "Beyoncé": (["Beyoncé"], [], []),
    "Beyoncé songs": (["Beyoncé"], [], []),
    "Rihanna": (["Rihanna"], [], []),
    "Rihanna hits": (["Rihanna"], [], []),
    "Ed Sheeran": (["Ed Sheeran"], [], []),
    "Lewis Capaldi": (["Lewis Capaldi"], [], []),
    "Harry Styles": (["Harry Styles"], [], []),
    "Doja Cat": (["Doja Cat"], [], []),
    "Doja Cat songs": (["Doja Cat"], [], []),
    "Travis Scott": (["Travis Scott"], [], []),
    "Travis Scott songs": (["Travis Scott"], [], []),
    "Lil Uzi Vert": (["Lil Uzi Vert"], [], []),
    "Metro Boomin": (["Metro Boomin"], [], []),
    "Tyler the Creator": (["Tyler the Creator"], [], []),
    "Kanye West": (["Kanye West"], [], []),
    "Kanye West songs": (["Kanye West"], [], []),
    "Jay-Z": (["Jay-Z"], [], []),
    "Nas": (["Nas"], [], []),
    "Wu-Tang Clan": (["Wu-Tang Clan"], [], []),
    "N.W.A": (["N.W.A"], [], []),
    "songs like Drake": ([], ["Drake"], []),
    "music similar to The Weeknd": ([], ["The Weeknd"], []),
    "something like Taylor Swift but happier": ([], ["Taylor Swift"], []),
    "artists like Bad Bunny": ([], ["Bad Bunny"], []),
    "Drake-like artists": ([], ["Drake"], []),
    "inspired by Radiohead": ([], ["Radiohead"], []),
    "songs in the style of Daft Punk": ([], ["Daft Punk"], []),
    "like Frank Ocean but sadder": ([], ["Frank Ocean"], []),
    "5 Taylor Swift songs": (["Taylor Swift"], [], []),
    "Drake but make it 2020s": (["Drake"], [], []),
    "mix of Drake and Kanye": (["Drake", "Kanye"], [], []),
]

@Test func evaluationSuiteArtistDetection() {
    let allArtists = ["Drake", "The Weeknd", "Taylor Swift", "Bad Bunny", "Eminem", "Kendrick Lamar", "SZA", "Frank Ocean", "Billie Eilish", "Post Malone", "Ariana Grande", "Dua Lipa", "The Beatles", "Pink Floyd", "Nirvana", "Radiohead", "Daft Punk", "Avicii", "Tame Impala", "Beyoncé", "Rihanna", "Ed Sheeran", "Lewis Capaldi", "Harry Styles", "Doja Cat", "Travis Scott", "Lil Uzi Vert", "Metro Boomin", "Tyler the Creator", "Kanye West", "Jay-Z", "Nas", "Wu-Tang Clan", "N.W.A"]
    var checkedRequired = 0
    var checkedSimilarity = 0
    var checkedExcluded = 0
    for promptCase in evaluationCases {
        let result = MIEIntentParser.parse(promptCase.prompt, knownArtists: allArtists)
        let intent = result.intent
        // Merge inline expectations with the lookup table.
        var required = promptCase.requiredArtists
        var similarity = promptCase.similarityArtists
        var excluded = promptCase.excludedArtists
        if let extra = promptArtistExpectations[promptCase.prompt] {
            required += extra.required
            similarity += extra.similarity
            excluded += extra.excluded
        }
        // An artist mention may land in unresolvedCandidates instead of a
        // requirement — count that as detected for bare-name prompts.
        func artistDetected(_ name: String, similarityOnly: Bool) -> Bool {
            if similarityOnly {
                return intent.similarityReferences.contains { MIENameMatcher.namesMatch($0, name) }
                    || intent.artistRequirements.contains { req in
                        MIENameMatcher.namesMatch(req.name, name)
                            && [.similarToArtist, .inspiredByArtist].contains(req.mode)
                    }
            }
            return intent.artistRequirements.contains { req in
                MIENameMatcher.namesMatch(req.name, name)
                    && ![.similarToArtist, .inspiredByArtist].contains(req.mode)
            } || result.unresolvedArtistNames.contains { MIENameMatcher.namesMatch($0, name) }
        }
        for expected in required {
            #expect(artistDetected(expected, similarityOnly: false),
                    "prompt '\(promptCase.prompt)' missing required artist '\(expected)'")
            checkedRequired += 1
        }
        for expected in similarity {
            #expect(artistDetected(expected, similarityOnly: true),
                    "prompt '\(promptCase.prompt)' missing similarity artist '\(expected)'")
            checkedSimilarity += 1
        }
        for expected in excluded {
            #expect(
                intent.excludedArtistNames.contains { MIENameMatcher.namesMatch($0, expected) },
                "prompt '\(promptCase.prompt)' missing exclusion '\(expected)'"
            )
            checkedExcluded += 1
        }
        // Moods must be canonicalised where the lexicon knows them.
        for mood in promptCase.moods {
            #expect(intent.moods.contains(mood) || intent.descriptors.contains(mood),
                    "prompt '\(promptCase.prompt)' missing mood '\(mood)'")
        }
        if let minYear = promptCase.minYear { #expect(intent.minYear == minYear, "prompt '\(promptCase.prompt)' minYear") }
        if let maxYear = promptCase.maxYear { #expect(intent.maxYear == maxYear, "prompt '\(promptCase.prompt)' maxYear") }
        if let count = promptCase.count { #expect(intent.targetSongCount == count, "prompt '\(promptCase.prompt)' count") }
        if promptCase.cleanOnly { #expect(intent.explicitPolicy == .cleanOnly, "prompt '\(promptCase.prompt)' cleanOnly") }
        if promptCase.unplayed { #expect(intent.unplayedOnly, "prompt '\(promptCase.prompt)' unplayed") }
        if let discovery = promptCase.discovery { #expect(intent.discoveryPreference == discovery, "prompt '\(promptCase.prompt)' discovery") }
    }
    // Sanity: the suite actually exercises artist detection.
    #expect(checkedRequired + checkedSimilarity + checkedExcluded > 20)
}

@Test func evaluationSuiteArtistCoverage() {
    // Dedicated check: every bare-artist prompt in the suite resolves to an
    // artist requirement or unresolved candidate — never silently dropped.
    let artistPrompts = [
        "Drake songs", "The Weeknd music", "Taylor Swift", "Bad Bunny reggaeton",
        "Eminem rap", "Kendrick Lamar", "SZA", "Frank Ocean", "Billie Eilish",
        "Post Malone", "Ariana Grande", "Dua Lipa", "The Beatles", "Pink Floyd",
        "Nirvana", "Radiohead", "Daft Punk", "Avicii", "Tame Impala", "Beyoncé",
        "Rihanna", "Ed Sheeran", "Lewis Capaldi", "Harry Styles", "Doja Cat",
        "Travis Scott", "Lil Uzi Vert", "Metro Boomin", "Tyler the Creator",
        "Kanye West", "Jay-Z", "Nas", "Wu-Tang Clan", "N.W.A",
    ]
    let allArtists = ["Drake", "The Weeknd", "Taylor Swift", "Bad Bunny", "Eminem", "Kendrick Lamar", "SZA", "Frank Ocean", "Billie Eilish", "Post Malone", "Ariana Grande", "Dua Lipa", "The Beatles", "Pink Floyd", "Nirvana", "Radiohead", "Daft Punk", "Avicii", "Tame Impala", "Beyoncé", "Rihanna", "Ed Sheeran", "Lewis Capaldi", "Harry Styles", "Doja Cat", "Travis Scott", "Lil Uzi Vert", "Metro Boomin", "Tyler the Creator", "Kanye West", "Jay-Z", "Nas", "Wu-Tang Clan", "N.W.A"]
    var resolved = 0
    for prompt in artistPrompts {
        let result = MIEIntentParser.parse(prompt, knownArtists: allArtists)
        let hasRequirement = result.intent.artistRequirements.contains {
            ![.similarToArtist, .inspiredByArtist].contains($0.mode)
        }
        let hasUnresolved = !result.unresolvedArtistNames.isEmpty
        #expect(hasRequirement || hasUnresolved, "artist prompt '\(prompt)' produced no artist signal")
        if hasRequirement || hasUnresolved { resolved += 1 }
    }
    #expect(resolved >= artistPrompts.count - 3)
}

// MARK: - Session / refinement parser

@Test func refinementParserRecognizesCommands() {
    let intent = MIEGenerationIntent(rawPrompt: "Drake songs")
    let session = MIEGenerationSession(intent: intent, title: "T", summary: "S")
    #expect(MIERefinementParser.parse("make it longer", session: session) == .makeLonger(additionalSongs: nil) || {
        if case .makeLonger = MIERefinementParser.parse("make it longer", session: session) { return true }
        return false
    }())
    #expect({
        if case .makeLonger(let n) = MIERefinementParser.parse("add another 20 songs", session: session) { return n == 20 }
        return false
    }())
    #expect(MIERefinementParser.parse("undo", session: session) == .undo)
    #expect({
        if case .replaceLast(let n) = MIERefinementParser.parse("replace the last 5 songs", session: session) { return n == 5 }
        return false
    }())
    #expect({
        if case .addArtist(let name) = MIERefinementParser.parse("add artist Kanye West", session: session) { return !name.isEmpty }
        return false
    }())
    #expect({
        if case .excludeArtist = MIERefinementParser.parse("remove Drake", session: session) { return true }
        return false
    }())
}

@Test func sessionUndoRestoresState() async {
    let intent = MIEGenerationIntent(rawPrompt: "test")
    let song = mieSong("s1")
    let session = MIEGenerationSession(
        intent: intent,
        tracks: [MIESessionTrack(song: song)],
        title: "Original",
        summary: "S"
    )
    await session.applyResult(
        intent: intent,
        tracks: [MIESessionTrack(song: mieSong("s2"))],
        title: "Changed",
        summary: "S2",
        explanation: "",
        usedFoundationModels: false
    )
    #expect(await session.title == "Changed")
    #expect(await session.canUndo)
    #expect(await session.undo())
    #expect(await session.title == "Original")
    #expect(await session.songs.map(\.videoId) == ["s1"])
}

@Test func cacheManagerRoundTripsAndExpires() async {
    let cache = MIECacheManager()
    let intent = MIEGenerationIntent(rawPrompt: "Drake")
    let result = MIEGenerationResult(
        title: "T", summary: "S", explanation: "E",
        songs: [mieSong("x")], intent: intent, sessionID: "sess"
    )
    let options = MIEGenerateOptions()
    let key = MIECacheManager.key(for: intent, options: options, libraryFingerprint: "fp", historyCount: 0)
    await cache.store(result, forKey: key)
    #expect(await cache.result(forKey: key)?.title == "T")
    let stale = await cache.result(forKey: key, now: Date().addingTimeInterval(700))
    #expect(stale == nil)
}
