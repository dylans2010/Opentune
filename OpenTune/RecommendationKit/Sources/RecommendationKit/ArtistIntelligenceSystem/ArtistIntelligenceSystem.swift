import Foundation

/// What the package knows about one artist for one user. Liking an
/// artist is distinct from liking every track by that artist.
public struct ArtistIntelligence: Hashable, Sendable {
    public var key: String
    public var displayName: String
    public var affinity: Double
    public var confidence: Double
    public var observations: Int
    public var lastUpdated: Date?
    public var trackAffinity: Double

    public init(
        key: String,
        displayName: String,
        affinity: Double,
        confidence: Double,
        observations: Int,
        lastUpdated: Date?,
        trackAffinity: Double
    ) {
        self.key = key
        self.displayName = displayName
        self.affinity = affinity
        self.confidence = confidence
        self.observations = observations
        self.lastUpdated = lastUpdated
        self.trackAffinity = trackAffinity
    }
}

public enum ArtistIntelligenceSystem {
    public static func describe(
        key: String,
        item: MusicItem? = nil,
        profile: UserMusicProfile,
        now: Date = Date()
    ) -> ArtistIntelligence {
        let entry = profile.artists.entries[key]
        let affinity = profile.artists.value(for: key, at: now)
        let confidence = profile.artists.confidence(for: key, at: now)
        return ArtistIntelligence(
            key: key,
            displayName: item?.artistName ?? key,
            affinity: affinity,
            confidence: confidence,
            observations: entry?.observations ?? 0,
            lastUpdated: entry?.lastUpdated,
            trackAffinity: item.map {
                profile.tracks.value(for: $0.id, at: now)
            } ?? 0
        )
    }

    /// The artists used as recommendation seeds, strongest first. At
    /// most `limit`, deduplicated by key with a stable ordering.
    public static func seedArtists(
        profile: UserMusicProfile,
        now: Date = Date(),
        limit: Int = 5
    ) -> [ArtistIntelligence] {
        var seen = Set<String>()
        return profile.artists.entries
            .filter { !$0.key.isEmpty }
            .map { describe(key: $0.key, profile: profile, now: now) }
            .filter { $0.affinity > 0.05 && seen.insert($0.key).inserted }
            .sorted {
                let left = $0.affinity * (0.5 + 0.5 * $0.confidence)
                let right = $1.affinity * (0.5 + 0.5 * $1.confidence)
                if left != right { return left > right }
                return $0.key < $1.key
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    /// Artists the user explores but has not settled on yet.
    public static func emergingArtists(
        profile: UserMusicProfile,
        now: Date = Date(),
        limit: Int = 10
    ) -> [ArtistIntelligence] {
        profile.artists.entries
            .map { describe(key: $0.key, profile: profile, now: now) }
            .filter { $0.affinity > 0.1 && $0.confidence > 0.05 && $0.confidence < 0.6 }
            .sorted { $0.affinity > $1.affinity }
            .prefix(max(0, limit))
            .map { $0 }
    }
}
