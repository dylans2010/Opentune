import Foundation

public struct MusicRediscoveryEngine: Sendable {
    public struct Configuration: Sendable, Hashable {
        public var poolLimit: Int
        public var quietThreshold: Double
        public var rejectionSkipRate: Double

        public init(
            poolLimit: Int = 1_000,
            quietThreshold: Double = 0.5,
            rejectionSkipRate: Double = 0.4
        ) {
            self.poolLimit = max(120, poolLimit)
            self.quietThreshold = AffinityMath.clamp(quietThreshold, 0, 1)
            self.rejectionSkipRate = AffinityMath.clamp(rejectionSkipRate, 0, 1)
        }

        public static let standard = Configuration()
    }

    public var configuration: Configuration

    public init(configuration: Configuration = .standard) {
        self.configuration = configuration
    }

    public func candidates(
        for request: RecommendationRequest,
        profile: UserMusicProfile,
        catalog: any RecommendationCatalog,
        limit: Int,
        now: Date = Date()
    ) async -> [RecommendationCandidate] {
        guard limit > 0 else { return [] }
        let pool = max(limit * 6, configuration.poolLimit)
        let library = await catalog.libraryItems(limit: pool)
        let quietHalfLife: TimeInterval = 14 * 86_400

        var scored: [(item: MusicItem, strength: Double)] = []
        for item in library where item.isTrack {
            guard !request.excludedItemIDs.contains(item.id) else { continue }
            guard ContextualIntelligenceSystem.allows(item, in: request.context) else { continue }
            let intelligence = TrackIntelligenceSystem.describe(item, profile: profile, now: now)
            guard intelligence.playCount >= 1, intelligence.affinity > 0 else { continue }
            let recency = AffinityMath.recency(
                lastPlayed: intelligence.lastPlayed,
                now: now,
                halfLife: quietHalfLife
            )
            guard recency < configuration.quietThreshold else { continue }
            let skipRate = AffinityMath.skipRate(
                plays: intelligence.playCount,
                skips: intelligence.skipCount,
                minimumSamples: 2
            )
            guard skipRate < configuration.rejectionSkipRate else { continue }
            let strength = intelligence.affinity
                * (1 - recency)
                * (0.5 + 0.5 * intelligence.confidence)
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
