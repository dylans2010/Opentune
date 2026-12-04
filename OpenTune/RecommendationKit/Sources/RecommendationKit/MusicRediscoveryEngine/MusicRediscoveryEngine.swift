import Foundation

/// Finds music the user previously enjoyed but has not listened to in a
/// while. It only recommends tracks with real positive history, and it
/// stops recommending a track that is consistently rejected again.
/// The pool is a bounded size (`Configuration.poolLimit`, 1,000 items by
/// default), not a small store-order prefix, so a favourite deep in a
/// large library stays reachable. The strength order returned here is a
/// stable presentation order; the caller's ranking remains the
/// authoritative order of the final bundle.
public struct MusicRediscoveryEngine: Sendable {
    public struct Configuration: Sendable, Hashable {
        /// How much of the library rediscovery looks at. Bounded so the
        /// scan stays cheap, wide enough that forgotten favourites deep
        /// in the library are not invisible.
        public var poolLimit: Int
        /// How quiet (recency in 0...1) a track must be before it is
        /// rediscovery material.
        public var quietThreshold: Double
        /// The skip-rate ceiling above which a track is considered
        /// rejected again.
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
            let plays = profile.playCounts[item.id, default: 0]
            guard plays >= 1 else { continue }
            let affinity = profile.tracks.value(for: item.id, at: now)
            guard affinity > 0 else { continue }
            let recency = AffinityMath.recency(
                lastPlayed: profile.lastPlayed[item.id],
                now: now,
                halfLife: quietHalfLife
            )
            guard recency < configuration.quietThreshold else { continue }
            let skips = profile.skipCounts[item.id, default: 0]
            let skipRate = AffinityMath.skipRate(plays: plays, skips: skips, minimumSamples: 2)
            guard skipRate < configuration.rejectionSkipRate else { continue }
            let confidence = profile.tracks.confidence(for: item.id, at: now)
            let strength = affinity * (1 - recency) * (0.5 + 0.5 * confidence)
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
