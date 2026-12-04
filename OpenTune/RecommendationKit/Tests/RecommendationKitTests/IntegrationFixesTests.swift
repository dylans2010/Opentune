import Foundation
import Testing
@testable import RecommendationKit

// Covers the findings that only exist once the package is wired to a
// consumer: served recommendations are recorded, feedback state survives
// a relaunch, and explicit material can be filtered by policy.
struct IntegrationFixesTests {

    @Test("Served recommendations drive the anti-repetition penalty")
    func servedRecommendationsAreRecorded() async {
        let learning = UserMusicLearningSystem()
        let now = Date(timeIntervalSince1970: 0)
        await learning.noteRecommended(["a", "b"], at: now)
        let profile = await learning.snapshot()
        #expect(profile.lastRecommended["a"] == now)
        #expect(profile.lastRecommended["b"] == now)
    }

    @Test("Feedback state survives a snapshot round trip")
    func feedbackStateIsPersisted() throws {
        let item = MusicItem(id: "t1", title: "Track")
        let feedback = RecommendationFeedback(
            recommendationID: "r1",
            item: item,
            objective: .quickPicks,
            outcome: .completed,
            modelVersion: 7
        )
        let vector = RecommendationFeatureVector([(.play, 1)])
        let state = RecommendationFeedbackSystem.State(
            records: [RecommendationFeedbackRecord(feedback: feedback, features: vector)],
            displayedOrder: ["r1"]
        )
        let snapshot = RecommendationLearningSnapshot(
            safeUserScope: "local",
            profile: UserMusicProfile(),
            models: [],
            feedback: state
        )
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(RecommendationLearningSnapshot.self, from: data)
        let restored = try #require(decoded.feedback)
        #expect(restored.records.count == 1)
        #expect(restored.records.first?.features == vector)
        #expect(restored.displayedOrder == ["r1"])
        #expect(restored.records.first?.feedback.modelVersion == 7)
    }

    @Test("Explicit content is carried and can be filtered by policy")
    func explicitContentIsFiltered() {
        let clean = MusicItem(id: "c", title: "Clean", isExplicit: false)
        let explicit = MusicItem(id: "e", title: "Explicit", isExplicit: true)
        #expect(!clean.isExplicit)
        #expect(explicit.isExplicit)
        #expect(RecommendationPolicy(objective: .forYou).allowExplicit)
        #expect(
            !RecommendationPolicy(objective: .forYou, allowExplicit: false).allowExplicit
        )
    }

    @Test("Persistence keeps feedback state when only models are saved")
    func modelSaveKeepsFeedback() async {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("recommendationkit-feedback-\(UUID().uuidString)")
        let storage = TemporaryStorage(root: root)
        let persistence = RecommendationPersistenceSystem(storage: storage)
        let item = MusicItem(id: "t1", title: "Track")
        let state = RecommendationFeedbackSystem.State(
            records: [
                RecommendationFeedbackRecord(
                    feedback: RecommendationFeedback(
                        recommendationID: "r1",
                        item: item,
                        objective: .quickPicks,
                        outcome: .skipped,
                        modelVersion: 3
                    ),
                    features: RecommendationFeatureVector()
                )
            ],
            displayedOrder: ["r1"]
        )
        _ = await persistence.save(
            profile: UserMusicProfile(),
            models: [],
            safeUserScope: "local",
            feedback: state
        )
        let model = PersonalizationModel.untrained(objective: .quickPicks)
        _ = await persistence.save(models: [model], safeUserScope: "local")
        let snapshot = await persistence.load(scope: "local")
        #expect(snapshot?.feedback?.records.count == 1)
        #expect(snapshot?.models.count == 1)
        try? FileManager.default.removeItem(at: root)
    }
}

private struct TemporaryStorage: RecommendationStorageLocation {
    var root: URL
    var persistentRoot: URL { root }
    var cacheRoot: URL { root }
}
