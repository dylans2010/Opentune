import Foundation

/// What the package knows about one track for one user, with provenance.
public struct TrackIntelligence: Hashable, Sendable {
    public var item: MusicItem
    public var affinity: Double
    public var confidence: Double
    public var playCount: Int
    public var skipCount: Int
    public var lastPlayed: Date?
    public var replayStrength: Double
    public var isKnown: Bool

    public init(
        item: MusicItem,
        affinity: Double,
        confidence: Double,
        playCount: Int,
        skipCount: Int,
        lastPlayed: Date?,
        replayStrength: Double
    ) {
        self.item = item
        self.affinity = affinity
        self.confidence = confidence
        self.playCount = playCount
        self.skipCount = skipCount
        self.lastPlayed = lastPlayed
        self.replayStrength = replayStrength
        self.isKnown = playCount > 0 || affinity > 0.2
    }
}

/// Builds track intelligence from the learned profile. It never
/// synthesizes a track: the `MusicItem` always comes from the catalog
/// (or the local library) through the application provider.
public enum TrackIntelligenceSystem {
    public static func describe(
        _ item: MusicItem,
        profile: UserMusicProfile,
        replayStrength: Double = 0,
        now: Date = Date()
    ) -> TrackIntelligence {
        let affinity = MusicPreferenceEngine.preference(
            scope: .track,
            key: item.id,
            profile: profile,
            now: now
        )
        return TrackIntelligence(
            item: item,
            affinity: affinity.value,
            confidence: affinity.confidence,
            playCount: profile.playCounts[item.id, default: 0],
            skipCount: profile.skipCounts[item.id, default: 0],
            lastPlayed: profile.lastPlayed[item.id],
            replayStrength: replayStrength
        )
    }

    /// Tracks the user returns to that they have not played recently
    /// (rediscovery pool), strongest first and deterministically ordered.
    public static func returnCandidates(
        profile: UserMusicProfile,
        minimumPlays: Int = 2,
        quietDays: Double = 14,
        now: Date = Date(),
        limit: Int = 40
    ) -> [(trackID: String, strength: Double)] {
        profile.playCounts
            .filter { $0.value >= minimumPlays }
            .compactMap { entry -> (String, Double)? in
                guard AffinityMath.recency(lastPlayed: profile.lastPlayed[entry.key], now: now, halfLife: quietDays * 86_400) < 0.5
                else { return nil }
                let affinity = profile.tracks.value(for: entry.key, at: now)
                let confidence = profile.tracks.confidence(for: entry.key, at: now)
                guard affinity > 0 else { return nil }
                return (entry.key, affinity * (0.5 + 0.5 * confidence))
            }
            .sorted {
                if $0.1 != $1.1 { return $0.1 > $1.1 }
                return $0.0 < $1.0
            }
            .prefix(max(0, limit))
            .map { (trackID: $0.0, strength: $0.1) }
    }
}
