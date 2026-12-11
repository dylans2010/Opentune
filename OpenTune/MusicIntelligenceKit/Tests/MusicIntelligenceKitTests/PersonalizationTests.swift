import XCTest
@testable import MusicIntelligenceKit
import MusicIntelligenceCXX

/// Tests for the C personalisation models and their Swift bridges.
final class PersonalizationTests: XCTestCase {
    // MARK: C models

    func testTasteVectorLearnsFromRewards() {
        guard let model = mi_taste_create(8, 0.2, 0) else { return XCTFail("model") }
        defer { mi_taste_destroy(model) }

        var liked = [Float](repeating: 0, count: 8)
        liked[0] = 1
        var disliked = [Float](repeating: 0, count: 8)
        disliked[1] = 1

        XCTAssertEqual(mi_taste_score(model, liked), 0.5, accuracy: 1e-4)
        for _ in 0..<24 {
            mi_taste_observe(model, liked, 1.0, 1.0)
            mi_taste_observe(model, disliked, 0.0, 1.0)
        }
        XCTAssertGreaterThan(mi_taste_score(model, liked), 0.65)
        XCTAssertLessThan(mi_taste_score(model, disliked), 0.35)
        XCTAssertEqual(mi_taste_updates(model), 48)
    }

    func testTasteVectorRoundTrips() {
        guard let model = mi_taste_create(4, 0.2, 0) else { return XCTFail("model") }
        defer { mi_taste_destroy(model) }
        let item: [Float] = [1, 0, 0, 0]
        for _ in 0..<10 { mi_taste_observe(model, item, 1.0, 1.0) }

        var vector = [Float](repeating: 0, count: 4)
        var bias: Float = 0
        mi_taste_export(model, &vector, &bias, 4)
        XCTAssertGreaterThan(vector[0], 0)

        guard let restored = mi_taste_create(4, 0.2, 0) else { return XCTFail("model") }
        defer { mi_taste_destroy(restored) }
        _ = mi_taste_import(restored, vector, bias, 4)
        XCTAssertEqual(mi_taste_score(restored, item), mi_taste_score(model, item), accuracy: 1e-5)
    }

    func testContextualBanditPrefersTheRewardedArm() {
        guard let model = mi_bandit_create(2, 4, 0.05) else { return XCTFail("bandit") }
        defer { mi_bandit_destroy(model) }
        let features: [Float] = [1, 0.5, 0.2, 0.1]
        for _ in 0..<12 {
            mi_bandit_update(model, 0, features, 1.0)
            mi_bandit_update(model, 1, features, 0.0)
        }
        XCTAssertGreaterThan(mi_bandit_score(model, 0, features), mi_bandit_score(model, 1, features))
    }

    func testSequenceModelNormalisesAndDecays() {
        guard let model = mi_seq_create(256, 3_600) else { return XCTFail("sequence") }
        defer { mi_seq_destroy(model) }
        let now = Date().timeIntervalSince1970
        for _ in 0..<3 { mi_seq_observe(model, 1, 2, now, 1) }
        mi_seq_observe(model, 1, 3, now, 1)

        XCTAssertEqual(mi_seq_score(model, 1, 2, now), 0.75, accuracy: 1e-3)
        XCTAssertEqual(mi_seq_score(model, 1, 3, now), 0.25, accuracy: 1e-3)

        // One half-life later the ratio holds, but the absolute weight is lower.
        var ids = [Int32](repeating: 0, count: 2)
        var scores = [Float](repeating: 0, count: 2)
        let count = mi_seq_top(model, 1, now, 2, &ids, &scores)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(ids[0], 2)
        XCTAssertEqual(mi_seq_score(model, 1, 2, now + 3_600), 0.75, accuracy: 1e-3)
    }

    func testProfileConfidenceRewardsDepth() {
        guard let model = mi_profile_create(256, 86_400) else { return XCTFail("profile") }
        defer { mi_profile_destroy(model) }
        let now = Date().timeIntervalSince1970
        for _ in 0..<30 { mi_profile_observe(model, 10, 1.0, 1.0, now) }
        for _ in 0..<2 { mi_profile_observe(model, 20, 1.0, 1.0, now) }

        XCTAssertGreaterThan(mi_profile_confidence(model, 10, now), mi_profile_confidence(model, 20, now))
        XCTAssertGreaterThan(mi_profile_value(model, 10, now), mi_profile_value(model, 20, now))

        var facets: [UInt32] = [10, 20]
        var weights: [Float] = [1, 1]
        let score = mi_profile_score(model, &facets, &weights, 2, now)
        XCTAssertGreaterThan(score, 0.5)
    }

    func testCalibrationMovesTowardObservedReward() {
        guard let model = mi_cal_create(10) else { return XCTFail("calibration") }
        defer { mi_cal_destroy(model) }
        for _ in 0..<20 { mi_cal_observe(model, 0.9, 0.3, 1) }
        XCTAssertLessThan(mi_cal_apply(model, 0.9), 0.85)
        XCTAssertGreaterThan(mi_cal_apply(model, 0.9), 0.3)
    }

    func testRankFusionPutsAgreedItemsFirst() {
        let lists: [[String]] = [["a", "b", "c"], ["c", "a", "b"]]
        let fused = RankFusionEngine.fuse(lists, k: 60, limit: 3)
        XCTAssertEqual(fused.count, 3)
        XCTAssertEqual(fused.first?.id, "a")
    }

    // MARK: Facade

    func testFacadeLearnsTasteProfileAndSequence() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)

        var pool: [MIMusicItem] = []
        for index in 0..<6 { pool.append(makeItem("jazz-\(index)", artist: "Jazz Artist", genre: "jazz", energy: 0.3)) }
        for index in 0..<6 { pool.append(makeItem("metal-\(index)", artist: "Metal Artist", genre: "metal", energy: 0.9)) }
        await intelligence.register(pool)

        var events: [MIEvent] = []
        for index in 0..<20 {
            let item = pool[index % 6]
            events.append(.playback(
                .playbackCompleted, item: item,
                at: Date().addingTimeInterval(Double(index) - 3_600), listened: 1
            ))
            if index > 0 {
                events.append(.playback(
                    .playbackStarted, item: item,
                    at: Date().addingTimeInterval(Double(index) - 3_590)
                ))
            }
        }
        await intelligence.record(events)

        let status = await intelligence.status()
        XCTAssertGreaterThan(status.tasteUpdates, 0, "The taste vector must learn from real events")
        XCTAssertGreaterThan(status.profileFacets, 0, "The facet profile must record real facets")
        XCTAssertGreaterThan(status.sequenceEdges, 0, "The sequence model must record real hand-overs")

        let snapshot = await intelligence.personalizationSnapshot()
        XCTAssertNotNil(snapshot["calibrationError"])
    }

    func testPersonalizationSurvivesRestart() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let song = makeItem("durable", artist: "Durable Artist", genre: "soul", energy: 0.4)

        let first = await makeIntelligence(directory: directory)
        await first.register([song])
        for _ in 0..<12 { await first.record(.playback(.liked, item: song)) }
        await first.flush()
        let before = await first.status()
        XCTAssertGreaterThan(before.tasteUpdates, 0)

        let second = await makeIntelligence(directory: directory)
        let after = await second.status()
        XCTAssertEqual(after.tasteUpdates, before.tasteUpdates, "The taste vector must survive a restart")
        XCTAssertEqual(after.profileFacets, before.profileFacets)
    }

    func testNewActivityKindsCarryHonestSignals() {
        XCTAssertEqual(MIEventKind.artistFollowed.rewardValue, 0.9)
        XCTAssertEqual(MIEventKind.songHidden.rewardValue, 0.05)
        XCTAssertTrue(MIEventKind.songHidden.isNegativeSignal)
        XCTAssertNil(MIEventKind.djModeSelected.rewardValue)
        XCTAssertNil(MIEventKind.sleepTimerSet.rewardValue)
    }
}

private extension MIEventKind {
    var rewardValue: Double? {
        MIEvent(kind: self).reward
    }

    var isNegativeSignal: Bool {
        MIEvent(kind: self).isNegative
    }
}
