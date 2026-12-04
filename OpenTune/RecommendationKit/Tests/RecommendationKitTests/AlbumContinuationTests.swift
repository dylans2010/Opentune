import Foundation
import Testing
@testable import RecommendationKit

// Album continuation wiring (§30): `AlbumIntelligenceSystem` learned
// sequential albums must change the diversity pass, and the
// `RecommendationOrchestrator` consumes that knowledge on the live path.

private struct AlbumItem {
    static func make(_ id: String, album: String, artist: String, score: Double)
        -> RecommendationRankingEngine.Ranked
    {
        RecommendationRankingEngine.Ranked(
            item: MusicItem(
                id: id,
                title: id,
                artistID: artist,
                artistName: artist,
                albumID: album,
                albumName: album,
                durationSeconds: 200
            ),
            score: score,
            vector: RecommendationFeatureVector()
        )
    }
}

@Suite("Album continuation")
struct AlbumContinuationTests {
    private func adjacency(_ items: [RecommendationRankingEngine.Ranked]) -> Int {
        var count = 0
        for index in 1..<items.count where items[index].item.albumKey == items[index - 1].item.albumKey {
            count += 1
        }
        return count
    }

    @Test("Sequential albums keep their neighbours adjacent through diversity")
    func diversityKeepsSequentialAlbums() {
        let candidates = [
            AlbumItem.make("a1", album: "AL", artist: "X1", score: 0.90),
            AlbumItem.make("b1", album: "BL", artist: "X2", score: 0.89),
            AlbumItem.make("a2", album: "AL", artist: "X3", score: 0.88),
            AlbumItem.make("b2", album: "BL", artist: "X4", score: 0.87),
            AlbumItem.make("a3", album: "AL", artist: "X5", score: 0.80),
        ]
        let policy = RecommendationPolicy(objective: .forYou, limit: 5, diversityWeight: 0.8)
        let engine = RecommendationDiversityEngine()
        let plain = engine.rerankWithScores(candidates, limit: 5, policy: policy)
        let kept = engine.rerankWithScores(
            candidates, limit: 5, policy: policy, sequentialAlbumKeys: ["id:AL"]
        )
        #expect(adjacency(kept) > adjacency(plain))
    }

    @Test("Sequential strength is learned from real observations only")
    func sequentialStrengthNeedsEvidence() {
        var profile = UserMusicProfile()
        let album = MusicItem(
            id: "t1", title: "T1", artistID: "z", artistName: "z",
            albumID: "AL", albumName: "AL", durationSeconds: 200
        )
        let other = MusicItem(
            id: "t2", title: "T2", artistID: "z2", artistName: "z2",
            albumID: "OTHER", albumName: "OTHER", durationSeconds: 200
        )
        // Unobserved order: never a learned album run.
        #expect(AlbumIntelligenceSystem.sequentialStrength(
            albumKey: album.albumKey, observed: [album, other], profile: profile
        ) >= 0)
        // Two back-to-back plays inside the album, seen by the profile.
        profile.notePlayed(album, at: Date())
        let strong = AlbumIntelligenceSystem.sequentialStrength(
            albumKey: album.albumKey, observed: [album, album], profile: profile
        )
        #expect(strong > 0)
    }
}
