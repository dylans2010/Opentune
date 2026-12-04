import Foundation
import XCTest
import RecommendationNative
import RecommendationRankingCXX
@testable import RecommendationKit

// MARK: - Fixtures

actor FakeCatalog: RecommendationCatalog {
    let items: [MusicItem]
    let library: [MusicItem]

    init(items: [MusicItem], library: [MusicItem] = []) {
        self.items = items
        self.library = library
    }

    func item(id: String) async -> MusicItem? {
        items.first { $0.id == id }
    }

    func libraryItems(limit: Int) async -> [MusicItem] {
        Array(library.prefix(max(0, limit)))
    }

    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem] {
        items
            .filter { $0.artistName == item.artistName && $0.id != item.id }
            .prefix(max(0, limit))
            .map { $0 }
    }

    func searchItems(matching query: String, limit: Int) async -> [MusicItem] {
        let token = query.split(separator: " ").first.map { String($0).lowercased() } ?? ""
        return items
            .filter {
                $0.genreName?.lowercased() == token || $0.artistName?.lowercased() == token
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    func popularItems(limit: Int) async -> [MusicItem] {
        Array(items.prefix(max(0, limit)))
    }
}

struct TemporaryStorage: RecommendationStorageLocation {
    let persistentRoot: URL
    let cacheRoot: URL

    init() {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecommendationKitTests-\(UUID().uuidString)", isDirectory: true)
        persistentRoot = base.appendingPathComponent("Support", isDirectory: true)
        cacheRoot = base.appendingPathComponent("Caches", isDirectory: true)
        try? FileManager.default.createDirectory(at: persistentRoot, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
    }
}

func musicItem(
    _ id: String,
    artist: String,
    genre: String,
    minutes: Double = 3,
    downloaded: Bool = true
) -> MusicItem {
    MusicItem(
        id: id,
        title: "Track \(id)",
        artistID: "artist-\(artist)",
        artistName: artist,
        albumID: "album-\(id)",
        albumName: "Album \(id)",
        genreName: genre,
        durationSeconds: minutes * 60,
        isDownloaded: downloaded
    )
}

// MARK: - Native kernels

final class NativeKernelTests: XCTestCase {
    func testCosineSimilarity() {
        let a = [1.0, 0, 0]
        let b = [1.0, 0, 0]
        let c = [0.0, 1, 0]
        let same = a.withUnsafeBufferPointer { left in
            b.withUnsafeBufferPointer { right in
                rk_cosine_similarity(left.baseAddress, right.baseAddress, 3)
            }
        }
        XCTAssertEqual(same, 1, accuracy: 1e-9)
        let orthogonal = a.withUnsafeBufferPointer { left in
            c.withUnsafeBufferPointer { right in
                rk_cosine_similarity(left.baseAddress, right.baseAddress, 3)
            }
        }
        XCTAssertEqual(orthogonal, 0, accuracy: 1e-9)
        XCTAssertEqual(rk_cosine_similarity(nil, nil, 3), 0, accuracy: 1e-9)
    }

    func testSoftmaxSumsToOneAndRejectsInvalidTemperature() {
        let scores = [1.0, 2, 3]
        var out = [Double](repeating: 0, count: 3)
        let status: Int32 = scores.withUnsafeBufferPointer { input in
            out.withUnsafeMutableBufferPointer { output in
                rk_softmax(input.baseAddress, 3, 1, output.baseAddress)
            }
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(out.reduce(0, +), 1, accuracy: 1e-9)
        let invalid: Int32 = scores.withUnsafeBufferPointer { input in
            out.withUnsafeMutableBufferPointer { output in
                rk_softmax(input.baseAddress, 3, 0, output.baseAddress)
            }
        }
        XCTAssertEqual(invalid, 3)
    }

    func testAudioAnalysisProducesRealFeatures() {
        let sampleRate = 44_100.0
        var samples = [Float](repeating: 0, count: 44_100)
        for index in 0..<samples.count {
            let t = Float(index) / Float(sampleRate)
            samples[index] = 0.4 * sin(2 * .pi * 440 * t)
        }
        var features = RKAudioFeatures()
        let status = samples.withUnsafeBufferPointer { buffer in
            rk_analyse_audio(buffer.baseAddress, samples.count, sampleRate, &features)
        }
        XCTAssertEqual(status, RK_OK)
        XCTAssertGreaterThan(features.rms, 0.1)
        XCTAssertGreaterThan(features.analyzed_frames, 0)
        XCTAssertGreaterThan(features.spectral_centroid_hz, 0)
        XCTAssertEqual(rk_analyse_audio(nil, 0, sampleRate, &features), RK_ERR_NULL)
    }
}

// MARK: - Ranking kernels

final class RankingKernelTests: XCTestCase {
    func testRankingBreaksTiesByInputIndex() {
        var matrix = [Double](repeating: 0, count: 3 * Int(RK_FEATURE_COUNT))
        matrix[3] = 0.5
        matrix[Int(RK_FEATURE_COUNT) + 3] = 0.5
        matrix[2 * Int(RK_FEATURE_COUNT) + 3] = 0.1
        let weights = [Double](repeating: 0, count: Int(RK_FEATURE_COUNT)).enumerated().map { index, _ in
            index == 3 ? 1.0 : 0.0
        }
        var order = [Int32](repeating: -1, count: 3)
        var scores = [Double](repeating: 0, count: 3)
        let status = matrix.withUnsafeBufferPointer { matrixBuffer in
            weights.withUnsafeBufferPointer { weightBuffer in
                order.withUnsafeMutableBufferPointer { orderBuffer in
                    scores.withUnsafeMutableBufferPointer { scoreBuffer in
                        rk_rank_candidates(
                            matrixBuffer.baseAddress,
                            nil,
                            nil,
                            3,
                            weightBuffer.baseAddress,
                            0,
                            0,
                            scoreBuffer.baseAddress,
                            orderBuffer.baseAddress,
                            3
                        )
                    }
                }
            }
        }
        XCTAssertEqual(status, RK_RANK_OK)
        XCTAssertEqual(order, [0, 1, 2])
    }

    func testRankingRejectsTooSmallCapacity() {
        let matrix = [Double](repeating: 0, count: 3 * Int(RK_FEATURE_COUNT))
        let weights = [Double](repeating: 0, count: Int(RK_FEATURE_COUNT))
        var order = [Int32](repeating: -1, count: 2)
        let status = matrix.withUnsafeBufferPointer { matrixBuffer in
            weights.withUnsafeBufferPointer { weightBuffer in
                rk_rank_candidates(
                    matrixBuffer.baseAddress, nil, nil, 3,
                    weightBuffer.baseAddress, 0, 0, nil, &order, 2
                )
            }
        }
        XCTAssertEqual(status, RK_RANK_ERR_CAPACITY)
    }

    func testTrainingStepIncreasesMargin() {
        var weights = [Double](repeating: 0, count: Int(RK_FEATURE_COUNT))
        weights[3] = 1
        var bias = 0.0
        let positive = [Double](repeating: 0, count: Int(RK_FEATURE_COUNT)).enumerated().map { index, _ in
            index == 3 ? 1.0 : 0.0
        }
        let negative = [Double](repeating: 0, count: Int(RK_FEATURE_COUNT)).enumerated().map { index, _ in
            index == 3 ? 0.1 : 0.0
        }
        let loss = rk_train_step(&weights, &bias, positive, negative, 0.1, 0)
        XCTAssertFalse(loss.isNaN)
        XCTAssertGreaterThan(weights[3], 1)
    }

    func testTopKCosine() {
        let query = [1.0, 0]
        let matrix = [1.0, 0, 0.0, 1.0, 0.6, 0.8]
        var indices = [Int32](repeating: -1, count: 2)
        var scores = [Double](repeating: 0, count: 2)
        let written = query.withUnsafeBufferPointer { queryBuffer in
            matrix.withUnsafeBufferPointer { matrixBuffer in
                indices.withUnsafeMutableBufferPointer { indexBuffer in
                    scores.withUnsafeMutableBufferPointer { scoreBuffer in
                        rk_topk_cosine(
                            queryBuffer.baseAddress,
                            matrixBuffer.baseAddress,
                            3,
                            2,
                            2,
                            indexBuffer.baseAddress,
                            scoreBuffer.baseAddress
                        )
                    }
                }
            }
        }
        XCTAssertEqual(written, 2)
        XCTAssertEqual(indices[0], 0)
        XCTAssertEqual(indices[1], 2)
    }
}

// MARK: - Learning

final class LearningTests: XCTestCase {
    func testCompletedPlayTeachesArtistAndGenre() async {
        let learning = UserMusicLearningSystem()
        let track = musicItem("t1", artist: "A", genre: "Rock")
        await learning.learn(from: ListeningEvent.completed(item: track, source: .library))
        let profile = await learning.snapshot()
        XCTAssertGreaterThan(profile.tracks.value(for: "t1"), 0.2)
        XCTAssertGreaterThan(profile.artists.value(for: track.artistKey), 0.1)
        XCTAssertGreaterThan(profile.genres.value(for: "rock"), 0.05)
        XCTAssertEqual(profile.playCounts["t1"], 1)
    }

    func testAccidentalSkipStaysUnreliable() async {
        let learning = UserMusicLearningSystem()
        let track = musicItem("t1", artist: "A", genre: "Rock")
        await learning.learn(from: ListeningEvent.skipped(item: track, at: 3))
        let profile = await learning.snapshot()
        XCTAssertEqual(profile.tracks.value(for: "t1"), 0, accuracy: 1e-9)
        XCTAssertEqual(profile.skipCounts["t1"], 1)
    }

    func testDuplicateEventIsLearnedOnce() async {
        let learning = UserMusicLearningSystem()
        let event = ListeningEvent.completed(item: musicItem("t1", artist: "A", genre: "Rock"))
        await learning.learn(from: event)
        await learning.learn(from: event)
        let profile = await learning.snapshot()
        XCTAssertEqual(profile.playCounts["t1"], 1)
    }

    func testDownloadIsNotAStrongPreference() async {
        let learning = UserMusicLearningSystem()
        let track = musicItem("t1", artist: "A", genre: "Rock")
        await learning.learn(from: ListeningEvent(kind: .downloaded, item: track))
        let profile = await learning.snapshot()
        XCTAssertLessThan(profile.tracks.value(for: "t1"), 0.3)
    }

    func testSeedingIsIdempotent() async {
        let learning = UserMusicLearningSystem()
        let first = await learning.seedIfNeeded(from: [musicItem("t1", artist: "A", genre: "Rock")])
        let second = await learning.seedIfNeeded(from: [musicItem("t2", artist: "B", genre: "Pop")])
        XCTAssertEqual(first, 1)
        XCTAssertEqual(second, 0)
    }
}

// MARK: - Embeddings

final class EmbeddingTests: XCTestCase {
    func testEmbeddingIsDeterministicAndNormalized() {
        let engine = MusicEmbeddingEngine()
        let track = musicItem("t1", artist: "A", genre: "Rock")
        let first = engine.embed(item: track)
        let second = engine.embed(item: track)
        XCTAssertEqual(first.vector, second.vector)
        XCTAssertEqual(first.vector.count, MusicEmbeddingEngine.dimensions)
        let norm = sqrt(first.vector.reduce(0) { $0 + $1 * $1 })
        XCTAssertEqual(norm, 1, accuracy: 1e-9)
        XCTAssertEqual(first.cosineSimilarity(with: second), 1, accuracy: 1e-9)
    }

    func testNearestReturnsSameArtistFirst() {
        let engine = MusicEmbeddingEngine()
        let query = musicItem("seed", artist: "A", genre: "Rock")
        let other = musicItem("other", artist: "B", genre: "Jazz")
        let same = musicItem("same", artist: "A", genre: "Rock")
        let neighbors = MusicSimilarityEngine.nearest(
            to: engine.embed(item: query),
            among: [(other, engine.embed(item: other)), (same, engine.embed(item: same))],
            limit: 2
        )
        XCTAssertEqual(neighbors.count, 2)
        XCTAssertEqual(neighbors[0].item.id, "same")
    }
}

// MARK: - Pipeline

final class PipelineTests: XCTestCase {
    func testRecommendationsResolveToRealCatalogItems() async {
        let catalog = FakeCatalog(
            items: (0..<12).map { musicItem("t\($0)", artist: "A\($0 % 3)", genre: "Rock") }
        )
        let system = MusicRecommendationsSystem.make(
            catalog: catalog,
            storage: TemporaryStorage(),
            scopeIdentifier: "Test User"
        )
        await system.start()
        let seed = musicItem("t0", artist: "A0", genre: "Rock")
        await system.handle(ListeningEvent.completed(item: seed))
        let bundle = await system.recommend(
            consumer: .home,
            context: RecommendationContextSnapshot(source: .library),
            seed: seed
        )
        XCTAssertFalse(bundle.isEmpty)
        for result in bundle.results {
            XCTAssertTrue(catalog.items.contains { $0.id == result.item.id })
        }
        await system.flush()
    }

    func testEmptyCatalogReturnsNoInventedTracks() async {
        let system = MusicRecommendationsSystem.make(
            catalog: FakeCatalog(items: []),
            storage: TemporaryStorage()
        )
        await system.start()
        let bundle = await system.recommend(consumer: .quickPicks)
        XCTAssertTrue(bundle.isEmpty)
        XCTAssertEqual(bundle.emptyReason, .noCandidates)
    }

    func testOfflineOnlyFiltersToDownloadedTracks() async {
        let all = [
            musicItem("a", artist: "A", genre: "Rock", downloaded: true),
            musicItem("b", artist: "B", genre: "Rock", downloaded: false),
        ]
        let system = MusicRecommendationsSystem.make(
            catalog: FakeCatalog(items: all, library: all),
            storage: TemporaryStorage()
        )
        await system.start()
        await system.handle(ListeningEvent.completed(item: all[0]))
        let bundle = await system.recommend(
            consumer: .offlineMix,
            context: RecommendationContextSnapshot(source: .offline, isOffline: true)
        )
        XCTAssertTrue(bundle.results.allSatisfy { $0.item.isDownloaded })
    }

    func testFeedbackIsRecordedOnlyForDisplayedRecommendations() async {
        let catalog = FakeCatalog(items: (0..<8).map { musicItem("t\($0)", artist: "A\($0)", genre: "Rock") })
        let system = MusicRecommendationsSystem.make(catalog: catalog, storage: TemporaryStorage())
        await system.start()
        let seed = musicItem("t0", artist: "A0", genre: "Rock")
        await system.handle(ListeningEvent.completed(item: seed))
        let bundle = await system.recommend(
            consumer: .quickPicks,
            context: RecommendationContextSnapshot(source: .library),
            seed: seed
        )
        guard let first = bundle.results.first else {
            return XCTFail("expected a recommendation")
        }
        let accepted = await system.recordFeedback(
            RecommendationFeedback(
                recommendationID: first.recommendationID,
                item: first.item,
                objective: bundle.objective,
                outcome: .completed,
                modelVersion: first.modelVersion
            )
        )
        XCTAssertTrue(accepted)
        let unknown = await system.recordFeedback(
            RecommendationFeedback(
                recommendationID: "never-displayed",
                item: first.item,
                objective: bundle.objective,
                outcome: .completed,
                modelVersion: first.modelVersion
            )
        )
        XCTAssertFalse(unknown)
        let statistics = await system.feedbackStatistics()
        XCTAssertGreaterThan(statistics.presented, 0)
    }
}

// MARK: - Persistence and privacy

final class PersistenceTests: XCTestCase {
    func testSnapshotSurvivesRelaunch() async {
        let storage = TemporaryStorage()
        let catalog = FakeCatalog(items: (0..<6).map { musicItem("t\($0)", artist: "A", genre: "Rock") })
        let first = MusicRecommendationsSystem.make(catalog: catalog, storage: storage)
        await first.start()
        await first.handle(ListeningEvent.completed(item: musicItem("t0", artist: "A", genre: "Rock")))
        await first.flush()

        let second = MusicRecommendationsSystem.make(catalog: catalog, storage: storage)
        await second.start()
        let profile = await second.learningProfile()
        XCTAssertEqual(profile.playCounts["t0"], 1)
    }

    func testCorruptFileIsMovedAside() async {
        let storage = TemporaryStorage()
        let persistence = RecommendationPersistenceSystem(storage: storage)
        let url = await persistence.fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("not json".utf8).write(to: url)
        let loaded = await persistence.load()
        XCTAssertNil(loaded)
        let aside = url.deletingLastPathComponent().appendingPathComponent("learning.unreadable.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: aside.path))
    }

    func testDeletionReallyRemovesLearning() async {
        let storage = TemporaryStorage()
        let catalog = FakeCatalog(items: [musicItem("t0", artist: "A", genre: "Rock")])
        let system = MusicRecommendationsSystem.make(catalog: catalog, storage: storage)
        await system.start()
        await system.handle(ListeningEvent.completed(item: musicItem("t0", artist: "A", genre: "Rock")))
        await system.flush()
        await system.deleteAllLearning()
        let profile = await system.learningProfile()
        XCTAssertTrue(profile.isEmpty)
    }
}

// MARK: - Metrics and evaluation

final class MetricsTests: XCTestCase {
    func testRankingMetrics() {
        XCTAssertEqual(RecommendationMetricsSystem.precisionAtK([1, 0, 1], k: 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(RecommendationMetricsSystem.recallAtK([1, 0, 1], k: 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(RecommendationMetricsSystem.ndcgAtK([1, 0, 0], k: 3), 1, accuracy: 1e-9)
        XCTAssertEqual(RecommendationMetricsSystem.meanReciprocalRank([0, 1]), 0.5, accuracy: 1e-9)
        XCTAssertEqual(RecommendationMetricsSystem.diversity(artistKeys: ["a", "a", "b"]), 2.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(RecommendationMetricsSystem.precisionAtK([], k: 3), 0, accuracy: 1e-9)
    }

    func testChronologicalSplitEvaluatesOnlyLaterFeedback() async {
        let feedback = RecommendationFeedbackSystem()
        let model = PersonalizationModel.untrained(objective: .quickPicks)
        for index in 0..<10 {
            let track = musicItem("t\(index)", artist: "A\(index)", genre: "Rock")
            let result = RecommendationResult(
                item: track,
                score: 0.5,
                confidence: 0.5,
                recommendationID: "r\(index)",
                modelVersion: model.version
            )
            await feedback.noteDisplayed(result)
            _ = await feedback.record(
                RecommendationFeedback(
                    recommendationID: "r\(index)",
                    item: track,
                    objective: .quickPicks,
                    outcome: index % 2 == 0 ? .completed : .skippedEarly,
                    occurredAt: Date(timeIntervalSince1970: Double(index) * 60),
                    modelVersion: model.version
                ),
                features: RecommendationScoringEngine().features(
                    for: track,
                    request: RecommendationRequest(consumer: .quickPicks),
                    profile: UserMusicProfile()
                )
            )
        }
        let records = await feedback.trainingRecords()
        let split = RecommendationEvaluationSystem().split(records, objective: .quickPicks)
        XCTAssertFalse(split.training.isEmpty)
        let latestTraining = split.training.last?.feedback.occurredAt ?? .distantPast
        let earliestEvaluationRecord = split.training.count < records.count
            ? records[split.training.count].feedback.occurredAt
            : Date.distantFuture
        XCTAssertLessThanOrEqual(latestTraining, earliestEvaluationRecord)
    }

    func testEvaluationReturnsNoMetricsWithoutData() {
        let result = RecommendationEvaluationSystem().evaluate(dataset: EvaluationDataset(examples: [])) { _ in 0 }
        XCTAssertTrue(result.metrics.isEmpty)
        XCTAssertEqual(result.exampleCount, 0)
    }
}
