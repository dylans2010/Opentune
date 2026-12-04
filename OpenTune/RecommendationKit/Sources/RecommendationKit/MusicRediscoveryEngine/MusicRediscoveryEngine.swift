import Foundation

/// Finds music the user previously enjoyed but has not listened to in a
/// while. It only recommends tracks with real positive history, and it
/// stops recommending a track that is consistently rejected again.
public struct MusicRediscoveryEngine: Sendable {
    public init() {}

    public func candidates(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        catalog: any RecommendationCatalog,
        limit: Int,
        now: Date = Date()
    ) async -> [RecommendationCandidate] {
        guard limit > 0 else { return [] }
        let library = await catalog.libraryItems(limit: max(limit * 6, 120))
        let quietHalfLife: TimeInterval = 14 * 86_400

        var scored: [(item: MusicItem, strength: Double)] = []
        for item in library where item.isTrack {
            guard !request.excludedItemIDs.contains(item.id) else { continue }
            guard ContextualIntelligenceSystem.allows(item, in: request.context) else { continue }
            let plays = profile.playCounts[item.id, default: 0]
            guard plays >= 1 else { continue }
            let affinity = profile.tracks.value(for: item.id, at: now)
            guard affinity > 0 else { continue }
            let recency = AffinityMath.recency(lastPlayed: profile.lastPlayed[item.id], now: now, halfLife: quietHalfLife)
            guard recency < 0.5 else { continue }
            let skips = profile.skipCounts[item.id, default: 0]
            let skipRate = AffinityMath.skipRate(plays: plays, skips: skips, minimumSamples: 2)
            guard skipRate < 0.4 else { continue }
            let strength = affinity * (1 - recency) * (0.5 + 0.5 * profile.tracks.confidence(for: item.id, at: now))
            scored.append((item, strength))
        }

        return scored
            .sorted {
                if $0.strength != $1.strength { return $0.strength > $1.strength }
                return $0.item.id < $1.item.id
            }
            .prefix(limit)
            .map { RecommendationCandidate(item: $0.item, sources: [.rediscovery]) }
    }
}
