import Foundation
import RecommendationKit
import RecommendationNative
import Testing

@Suite("Intelligence fixes")
struct IntelligenceFixesTests {
    // MARK: Evaluation and experiments

    @Test("Precision@k divides by k, not by the candidate count")
    func precisionUsesStandardDenominator() {
        #expect(RecommendationMetricsSystem.precisionAtK([1, 0, 0], k: 5) == 0.2)
        #expect(RecommendationMetricsSystem.precisionAtK([1, 0], k: 2) == 0.5)
        #expect(RecommendationMetricsSystem.precisionAtK([1, 0, 0], k: 0) == 0)
    }

    @Test("evaluate reports per-example values behind its aggregates")
    func evaluateReportsPerExampleValues() {
        let dataset = EvaluationFixtures.dataset(examples: 4)
        let system = RecommendationEvaluationSystem()
        let result = system.evaluate(dataset: dataset) { $0[.trackAffinity] }
        #expect(result.exampleCount == 4)
        #expect(result.metrics["precision@1"] == 1)
        #expect(result.metrics["mrr"] == 1)
        #expect(result.perExample["precision@1"]?.count == 4)
    }

    @Test("baselines never score with the live model")
    func baselinesAreUntrainedDefaults() {
        let dataset = EvaluationFixtures.dataset(examples: 3)
        let system = RecommendationEvaluationSystem()
        let model = PersonalizationModel.untrained(objective: .forYou)
        let baselines = system.baselineResults(dataset: dataset, model: model)
        #expect(Set(baselines.keys) == ["untrained", "play-count", "recency", "content"])
        let untrainedScore = system.evaluate(dataset: dataset) { model.score($0) }
        #expect(baselines["untrained"]?.metrics == untrainedScore.metrics)
    }

    @Test("compare refuses to activate a change on a tiny sample")
    func compareRequiresSampleSize() {
        let baseline = EvaluationFixtures.aggregate(metric: 0.1, perExample: [0, 0, 0, 0, 0])
        let candidate = EvaluationFixtures.aggregate(metric: 0.9, perExample: [1, 1, 1, 1, 1])
        let comparison = RecommendationExperimentSystem().compare(
            baseline: baseline,
            candidate: candidate
        )
        #expect(comparison.shouldActivate == false)
        #expect(comparison.reason.contains("insufficient"))
        #expect(comparison.sampleCount == 5)
    }

    @Test("compare activates a significant, consistent improvement")
    func compareDetectsSignificantImprovement() {
        let baseline = EvaluationFixtures.aggregate(
            metric: 0.2,
            perExample: [Double](repeating: 0, count: 120)
        )
        let candidate = EvaluationFixtures.aggregate(
            metric: 0.7,
            perExample: [Double](repeating: 1, count: 120)
        )
        let comparison = RecommendationExperimentSystem().compare(
            baseline: baseline,
            candidate: candidate
        )
        #expect(comparison.shouldActivate == true)
        #expect(comparison.pValue != nil)
        #expect((comparison.pValue ?? 1) < 0.05)
        #expect(comparison.sampleCount == 120)
    }

    @Test("compare rejects an aggregate gain with no per-example evidence")
    func compareRejectsAggregateOnlyGain() {
        let baseline = EvaluationResult(metrics: ["precision@1": 0.2], exampleCount: 200)
        let candidate = EvaluationResult(metrics: ["precision@1": 0.7], exampleCount: 200)
        let comparison = RecommendationExperimentSystem().compare(
            baseline: baseline,
            candidate: candidate
        )
        #expect(comparison.shouldActivate == false)
        #expect(comparison.pValue == nil)
    }

    // MARK: Temporal and contextual

    @Test("dominantBand returns a band, never an hour key")
    func dominantBandReturnsBand() {
        var profile = UserMusicProfile(now: Date(timeIntervalSince1970: 0))
        var evening = AffinityTable(halfLife: 60 * 86_400)
        evening.observe(
            key: "artist:id:a",
            target: 1,
            weight: 1,
            at: Date(timeIntervalSince1970: 0),
            capacity: 256
        )
        profile.hours["21"] = evening
        let band = TemporalIntelligenceEngine.dominantBand(
            profile: profile,
            now: Date(timeIntervalSince1970: 0)
        )
        #expect(band == "evening")
    }

    @Test("weekend listening is learned separately from weekdays")
    func weekendBehaviourIsLearned() throws {
        let calendar = Calendar(identifier: .gregorian)
        let saturday = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 20))
        )
        let item = MusicItem(
            id: "t1",
            title: "Track",
            artistName: "Artist",
            genreName: "Rock"
        )
        let event = ListeningEvent(
            kind: .playbackCompleted,
            item: item,
            occurredAt: saturday,
            listenedSeconds: 200,
            source: .library
        )
        var profile = UserMusicProfile(now: saturday)
        ContextualIntelligenceSystem.record(event: event, in: &profile, calendar: calendar)
        let weekend = ContextualIntelligenceSystem.dayKindRelevance(
            scope: .artist,
            key: item.artistKey,
            at: saturday,
            profile: profile,
            calendar: calendar
        )
        #expect(weekend > 0)
    }

    @Test("hour bands are the four documented bands")
    func hourBandsAreDocumented() {
        #expect(ContextualIntelligenceSystem.band(hour: 8) == "morning")
        #expect(ContextualIntelligenceSystem.band(hour: 14) == "afternoon")
        #expect(ContextualIntelligenceSystem.band(hour: 19) == "evening")
        #expect(ContextualIntelligenceSystem.band(hour: 2) == "lateNight")
        #expect(ContextualIntelligenceSystem.band(hour: 24) == "lateNight")
    }

    // MARK: Genre, album, embedding

    @Test("Genre paths never split a comma inside a genre name")
    func genrePathDoesNotSplitCommas() {
        #expect(GenreIntelligenceSystem.path(from: "Rock, Pop") == ["Rock, Pop"])
        #expect(
            GenreIntelligenceSystem.path(from: "Rock / Alternative > Indie")
                == ["Rock", "Alternative", "Indie"]
        )
    }

    @Test("Album sequential strength is independent from album affinity")
    func albumSequentialStrengthIsReal() {
        let first = MusicItem(id: "a1", title: "One", artistName: "X", albumName: "Album")
        let second = MusicItem(id: "a2", title: "Two", artistName: "X", albumName: "Album")
        var profile = UserMusicProfile(now: Date(timeIntervalSince1970: 0))
        profile.playCounts[first.id] = 1
        profile.playCounts[second.id] = 1
        let strength = AlbumIntelligenceSystem.sequentialStrength(
            albumKey: first.albumKey,
            observed: [first, second],
            profile: profile
        )
        #expect(strength == 1)
        #expect(
            AlbumIntelligenceSystem.sequentialStrength(
                albumKey: first.albumKey,
                observed: [first],
                profile: profile
            ) == 0
        )
    }

    @Test("Embeddings keep track identity")
    func embeddingsKeepTrackIdentity() {
        let engine = MusicEmbeddingEngine()
        let left = engine.embed(
            item: MusicItem(id: "x1", title: "Same", artistName: "A", albumName: "B", genreName: "Rock")
        )
        let right = engine.embed(
            item: MusicItem(id: "x2", title: "Same", artistName: "A", albumName: "B", genreName: "Rock")
        )
        #expect(left.vector != right.vector)
        let repeatLeft = engine.embed(
            item: MusicItem(id: "x1", title: "Same", artistName: "A", albumName: "B", genreName: "Rock")
        )
        #expect(left.vector == repeatLeft.vector)
    }

    // MARK: Feature extraction and graph

    @Test("Energy bucket stays inside its documented range")
    func energyBucketIsBounded() {
        var analysis = RKAudioFeatures()
        analysis.analyzed_frames = 1_024
        analysis.rms = 0.9
        analysis.spectral_flux = 120
        let features = MusicFeatureExtractionEngine.features(
            for: MusicItem(id: "t", title: "T"),
            analysis: analysis
        )
        #expect(features.hasEnergy)
        #expect(features.energyBucket > 0)
        #expect(features.energyBucket <= 1)
    }

    @Test("Forgetting matches whole entity keys, not substrings")
    func forgetMatchesWholeKeys() async {
        let graph = MusicRelationshipGraph()
        await graph.relate("name:ac", to: "name:dc", kind: .userRepeat, weight: 1)
        await graph.relate("name:a", to: "name:b", kind: .userRepeat, weight: 1)
        await graph.forget("name:a")
        let forgotten = await graph.weight(from: "name:a", to: "name:b", kind: .userRepeat)
        let kept = await graph.weight(from: "name:ac", to: "name:dc", kind: .userRepeat)
        #expect(forgotten == 0)
        #expect(kept > 0)
    }

    @Test("Catalog ingestion actually creates relationship edges")
    func catalogIngestionCreatesEdges() async {
        let graph = MusicRelationshipGraph()
        let item = MusicItem(
            id: "t1",
            title: "Track",
            artistID: "ar1",
            artistName: "Artist",
            albumID: "al1",
            albumName: "Album",
            genreName: "Rock"
        )
        await graph.observeCatalog([item], at: Date(timeIntervalSince1970: 0))
        let albumToArtist = await graph.weight(from: "id:al1", to: "id:ar1", kind: .albumRelation)
        let artistToGenre = await graph.weight(from: "id:ar1", to: "rock", kind: .artistCatalogRelation)
        #expect(albumToArtist > 0)
        #expect(artistToGenre > 0)
    }
}
