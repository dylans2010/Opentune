import Foundation
import Testing
@testable import RecommendationKit

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400

private func makeItem(
    _ id: String,
    artist: String = "Artist A",
    genre: String = "rock",
    releaseYear: Int? = nil,
    liked: Bool = false
) -> MusicItem {
    MusicItem(
        id: id,
        title: "Track \(id)",
        artistID: artist,
        artistName: artist,
        genreName: genre,
        durationSeconds: 200,
        isLiked: liked,
        releaseYear: releaseYear
    )
}

private func makeModel(objective: RecommendationObjective = .forYou, weights: [Double] = []) -> PersonalizationModel {
    PersonalizationModel(
        objective: objective,
        weights: weights,
        bias: 0,
        trainedExamples: 100,
        updatedAt: now
    )
}

private actor TestCatalog: RecommendationCatalog {
    private var items: [String: MusicItem]
    private var library: [MusicItem]
    private var popular: [MusicItem]
    private var related: [String: [MusicItem]]
    private var searches: [String: [MusicItem]]

    init(
        items: [MusicItem] = [],
        library: [MusicItem] = [],
        popular: [MusicItem] = [],
        related: [String: [MusicItem]] = [:],
        searches: [String: [MusicItem]] = [:]
    ) {
        self.items = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        self.library = library
        self.popular = popular
        self.related = related
        self.searches = searches
    }

    func item(id: String) async -> MusicItem? { items[id] }
    func libraryItems(limit: Int) async -> [MusicItem] { Array(library.prefix(limit)) }
    func popularItems(limit: Int) async -> [MusicItem] { Array(popular.prefix(limit)) }
    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem] {
        Array((related[item.id] ?? []).prefix(limit))
    }
    func searchItems(matching query: String, limit: Int) async -> [MusicItem] {
        for (needle, items) in searches where query.contains(needle) {
            return Array(items.prefix(limit))
        }
        return []
    }
}

@Suite("Ranking and retrieval fixes")
struct RankingFixesTests {
    @Test("Training features do not depend on the diversity policy knob")
    func featuresIgnorePolicyKnob() {
        let item = makeItem("t1")
        var profile = UserMusicProfile()
        profile.notePlayed(item, at: now)
        profile.notePlayed(item, at: now)
        profile.skipCounts[item.id] = 2

        let engine = RecommendationScoringEngine()
        let narrow = RecommendationRequest(
            consumer: .home,
            policy: RecommendationPolicy(objective: .forYou, diversityWeight: 0.2)
        )
        let wide = RecommendationRequest(
            consumer: .home,
            policy: RecommendationPolicy(objective: .forYou, diversityWeight: 0.95)
        )
        let left = engine.features(for: item, request: narrow, profile: profile, now: now)
        let right = engine.features(for: item, request: wide, profile: profile, now: now)
        #expect(left.values == right.values)
        #expect(left[.negative] == 0)
        #expect(left[.skip] > 0)
    }

    @Test("Scoring reserves the requested exploration share of the selected set")
    func explorationQuotaSelectsUnfamiliar() {
        let familiar = (0..<4).map { makeItem("f\($0)") }
        let unfamiliar = (0..<4).map { makeItem("u\($0)") }
        let all = (familiar + unfamiliar).map { item in
            (
                item: item,
                vector: item.id.hasPrefix("u")
                    ? RecommendationFeatureVector([(.novelty, 1)])
                    : RecommendationFeatureVector([(.novelty, 0)]),
                confidence: 1.0
            )
        }
        let engine = RecommendationScoringEngine()
        let model = makeModel()

        let policy = RecommendationPolicy(objective: .discovery, limit: 4, explorationRate: 0.5)
        let selected = engine.scored(all, model: model, policy: policy)
        #expect(selected.count == 4)
        #expect(selected.filter(\.isExploration).count == 2)

        let conservative = RecommendationPolicy(objective: .quickPicks, limit: 4, explorationRate: 0)
        let plain = engine.scored(all, model: model, policy: conservative)
        #expect(plain.filter(\.isExploration).isEmpty)
    }

    @Test("minimumConfidence filters only when confident alternatives remain")
    func minimumConfidenceKeepsOutput() {
        let candidates = (0..<3).map { index in
            (item: makeItem("c\(index)"), vector: RecommendationFeatureVector(), confidence: 0.1)
        }
        let policy = RecommendationPolicy(objective: .forYou, limit: 3, minimumConfidence: 0.8)
        let selected = RecommendationScoringEngine().scored(candidates, model: makeModel(), policy: policy)
        #expect(selected.count == 3)
    }

    @Test("Diversity keeps a relevance floor and returns order-determining scores")
    func diversityFloorAndScores() {
        let item = makeItem("a1", artist: "Same Artist")
        let other = makeItem("b1", artist: "Other Artist")
        let ranked = [
            RecommendationRankingEngine.Ranked(item: item, score: 1, vector: RecommendationFeatureVector()),
            RecommendationRankingEngine.Ranked(item: other, score: 0, vector: RecommendationFeatureVector()),
        ]
        let engine = RecommendationDiversityEngine()
        let policy = RecommendationPolicy(objective: .forYou, limit: 2, diversityWeight: 1)
        let first = engine.rerankWithScores(
            ranked,
            limit: 2,
            policy: policy,
            weights: RecommendationDiversityEngine.Weights(artist: 1, album: 0, genre: 0, track: 0)
        )
        #expect(first.count == 2)
        #expect(first.first?.score == 1)
        #expect(first.first?.item.id == item.id)

        let repeated = [
            RecommendationRankingEngine.Ranked(item: makeItem("a1", artist: "Same Artist"), score: 1, vector: RecommendationFeatureVector()),
            RecommendationRankingEngine.Ranked(item: makeItem("a2", artist: "Same Artist"), score: 1, vector: RecommendationFeatureVector()),
            RecommendationRankingEngine.Ranked(item: makeItem("a3", artist: "Same Artist"), score: 0.99, vector: RecommendationFeatureVector()),
        ]
        let floored = engine.rerankWithScores(
            repeated,
            limit: 3,
            policy: policy,
            weights: RecommendationDiversityEngine.Weights(artist: 5, album: 0, genre: 0, track: 0),
            relevanceFloor: 0.25
        )
        #expect(floored.count == 3)
        #expect(floored.allSatisfy { $0.score >= 0.25 - 1e-9 })
        #expect(zip(floored, floored.dropFirst()).allSatisfy { $0.score >= $1.score - 1e-9 })
    }

    @Test("Swift ranking stage reports no fallback and keeps scores ordered")
    func swiftRankingIsOrderDetermining() {
        let candidates = (0..<5).map { index in
            (
                item: makeItem("r\(index)", artist: "Artist \(index % 2)"),
                score: Double(5 - index),
                vector: RecommendationFeatureVector()
            )
        }
        let outcome = RecommendationRankingEngine().rankWithDiagnostics(
            candidates,
            model: makeModel(),
            diversityWeight: 0.2,
            diversity: RankingDiversityStage.swift
        )
        #expect(outcome.usedFallback == false)
        #expect(outcome.diversityStage == .swift)
        #expect(zip(outcome.ranked, outcome.ranked.dropFirst()).allSatisfy { $0.score >= $1.score - 1e-9 })
    }

    @Test("Retrieval produces the sequence source and normalises genre keys")
    func retrievalSources() async {
        let seed = makeItem("seed", artist: "Seed Artist")
        let next = makeItem("next", artist: "Other Artist")
        let catalog = TestCatalog(items: [seed, next], library: [seed, next])

        let sequencer = MusicSequencePredictionEngine()
        let session = UUID()
        await sequencer.ingest(ListeningEvent(
            kind: .playbackCompleted,
            item: seed,
            occurredAt: now - 1_000,
            sessionID: session
        ))
        await sequencer.ingest(ListeningEvent(
            kind: .playbackCompleted,
            item: next,
            occurredAt: now,
            sessionID: session
        ))

        let request = RecommendationRequest(consumer: .home, seedItem: seed)
        let candidates = await CandidateRetrievalEngine().candidates(
            for: request,
            profile: UserMusicProfile(),
            catalog: catalog,
            sequencer: sequencer,
            now: now
        )
        #expect(candidates.contains { $0.sources.contains(.sequence) })
        #expect(CandidateRetrievalEngine.genreComponents("Rock, Pop").contains("pop"))
        #expect(CandidateRetrievalEngine.genreComponents("rock/pop") == ["rock", "pop"])
    }

    @Test("Cold start counts observations, not table entries")
    func coldStartCountsObservations() async {
        let items = (0..<40).map { makeItem("c\($0)") }
        var profile = UserMusicProfile()
        for item in items {
            profile.tracks.observe(key: item.id, target: 1, weight: 1, at: now)
        }
        #expect(profile.tracks.count == 40)
        #expect(ColdStartLearningSystem.observationCount(profile) == 40)
        let system = ColdStartLearningSystem()
        #expect(system.basis(for: profile) != .learned)

        var played = UserMusicProfile()
        played.playCounts["b"] = 1
        played.playCounts["a"] = 5
        let ordered = await system.candidates(
            profile: played,
            catalog: TestCatalog(library: [makeItem("a"), makeItem("b")]),
            excluding: [],
            limit: 2
        )
        #expect(ordered.first?.item.id == "a")
    }

    @Test("Rediscovery reaches a quiet favourite deep in a large library")
    func rediscoveryReachesDeepLibrary() async {
        let library = (0..<500).map { makeItem("p\($0)") }
        let deep = library[499]
        var profile = UserMusicProfile()
        let longAgo = now - 60 * day
        profile.notePlayed(deep, at: longAgo)
        profile.tracks.observe(key: deep.id, target: 1, weight: 4, at: longAgo)

        let candidates = await MusicRediscoveryEngine().candidates(
            for: RecommendationRequest(consumer: .rediscover),
            profile: profile,
            catalog: TestCatalog(items: library, library: library),
            limit: 5,
            now: now
        )
        #expect(candidates.contains { $0.item.id == deep.id })
    }

    @Test("Discovery prefers newer releases and never re-serves a permanent rejection")
    func discoveryUsesReleaseYear() async {
        let seed = makeItem("seed", artist: "Seed Artist")
        let fresh = makeItem("fresh", artist: "New Artist", releaseYear: 2026)
        let stale = makeItem("stale", artist: "Old Artist", releaseYear: 1990)
        let rejected = makeItem("rejected", artist: "Hated Artist", releaseYear: 2026)

        var profile = UserMusicProfile()
        profile.notePlayed(seed, at: now - 5 * day)
        for _ in 0..<12 {
            profile.tracks.observe(key: rejected.id, target: -1, weight: 4, at: now)
        }

        let catalog = TestCatalog(
            items: [seed, fresh, stale, rejected],
            related: [seed.id: [stale, fresh, rejected]]
        )
        let candidates = await MusicDiscoveryEngine().candidates(
            for: RecommendationRequest(consumer: .discover, seedItem: seed),
            profile: profile,
            catalog: catalog,
            limit: 3,
            now: now
        )
        #expect(candidates.first?.item.id == "fresh")
        #expect(!candidates.contains { $0.item.id == "rejected" })
    }

    @Test("Explanations are verified and the rediscovery reason exists")
    func explanationsAreVerified() {
        let engine = RecommendationExplanationEngine()
        let candidate = makeItem("x", artist: "Beloved Artist")
        var profile = UserMusicProfile()
        for _ in 0..<4 {
            profile.artists.observe(key: candidate.artistKey, target: 1, weight: 2, at: now)
        }
        var weights = [Double](repeating: 0, count: RecommendationFeatureVector.count)
        weights[ScoringFeature.artistAffinity.rawValue] = 1
        var features = RecommendationFeatureVector()
        features[.artistAffinity] = 1

        let explanation = engine.explain(
            candidate: candidate,
            features: features,
            model: makeModel(weights: weights),
            context: .init(profile: profile, now: now)
        )
        #expect(explanation?.reason == RecommendationExplanation.Reason.favoriteArtist("Beloved Artist"))

        // A seed played once must not claim "you play often".
        let seed = makeItem("seed", artist: "Rarely Played")
        var seedWeights = [Double](repeating: 0, count: RecommendationFeatureVector.count)
        seedWeights[ScoringFeature.seedArtist.rawValue] = 1
        var seedFeatures = RecommendationFeatureVector()
        seedFeatures[.seedArtist] = 1
        let unverified = engine.explain(
            candidate: candidate,
            features: seedFeatures,
            model: makeModel(weights: seedWeights),
            context: .init(seed: seed, profile: UserMusicProfile(), now: now)
        )
        #expect(unverified == nil)

        // A rediscovery request explains a rediscovered favourite.
        var quiet = UserMusicProfile()
        let deep = makeItem("deep")
        quiet.notePlayed(deep, at: now - 60 * day)
        quiet.tracks.observe(key: deep.id, target: 1, weight: 4, at: now - 60 * day)
        let rediscovered = engine.explain(
            candidate: deep,
            features: RecommendationFeatureVector(),
            model: makeModel(),
            context: .init(profile: quiet, objective: .rediscovery, now: now)
        )
        #expect(rediscovered?.reason == RecommendationExplanation.Reason.rediscoveredFavorite(deep.title))
    }

    @Test("Sequence transitions decay with a true half-life")
    func sequenceTransitionsDecay() async {
        let current = makeItem("a")
        let old = makeItem("old")
        let recent = makeItem("new")
        let engine = MusicSequencePredictionEngine(transitionHalfLife: 10 * day)
        let oldSession = UUID()
        await engine.ingest(ListeningEvent(kind: .playbackCompleted, item: current, occurredAt: now - 120 * day, sessionID: oldSession))
        await engine.ingest(ListeningEvent(kind: .playbackCompleted, item: old, occurredAt: now - 120 * day + 1, sessionID: oldSession))
        let recentSession = UUID()
        await engine.ingest(ListeningEvent(kind: .playbackCompleted, item: current, occurredAt: now, sessionID: recentSession))
        await engine.ingest(ListeningEvent(kind: .playbackCompleted, item: recent, occurredAt: now, sessionID: recentSession))

        let oldLikelihood = await engine.likelihood(of: old, after: current, now: now)
        let recentLikelihood = await engine.likelihood(of: recent, after: current, now: now)
        #expect(recentLikelihood > oldLikelihood)
    }

    @Test("Stale listening patterns fade out")
    func patternsDecay() async {
        let engine = ListeningPatternEngine(observationHalfLife: 30 * day)
        let oldSession = UUID()
        for offset in 0..<7 {
            await engine.ingest(ListeningEvent(
                kind: .playbackCompleted,
                item: makeItem("x\(offset % 2)", artist: offset % 2 == 0 ? "A" : "B"),
                occurredAt: now - 400 * day + Double(offset),
                sessionID: oldSession
            ))
        }
        // Three A|B observations exist, but they are a year old: with a
        // 30-day half-life the evidence has decayed below the floor.
        let stale = await engine.patterns(now: now)
        #expect(stale.isEmpty)

        let freshSession = UUID()
        for offset in 0..<7 {
            await engine.ingest(ListeningEvent(
                kind: .playbackCompleted,
                item: makeItem("y\(offset % 2)", artist: offset % 2 == 0 ? "C" : "D"),
                occurredAt: now - 2 * Double(offset),
                sessionID: freshSession
            ))
        }
        let fresh = await engine.patterns(now: now)
        #expect(!fresh.isEmpty)
    }
}
