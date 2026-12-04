import Foundation

/// Album-level knowledge for one user, learned independently from track
/// and artist affinity: an album repeatedly played through is a stronger
/// signal than one track from it being liked.
public struct AlbumIntelligence: Hashable, Sendable {
    public var key: String
    public var displayName: String
    public var artistKey: String
    public var affinity: Double
    public var confidence: Double
    public var observations: Int
    public var sequentialStrength: Double

    public init(
        key: String,
        displayName: String,
        artistKey: String,
        affinity: Double,
        confidence: Double,
        observations: Int,
        sequentialStrength: Double
    ) {
        self.key = key
        self.displayName = displayName
        self.artistKey = artistKey
        self.affinity = affinity
        self.confidence = confidence
        self.observations = observations
        self.sequentialStrength = sequentialStrength
    }
}

public enum AlbumIntelligenceSystem {
    public static func describe(
        item: MusicItem,
        profile: UserMusicProfile,
        now: Date = Date()
    ) -> AlbumIntelligence {
        let key = item.albumKey
        let entry = profile.albums.entries[key]
        return AlbumIntelligence(
            key: key,
            displayName: item.albumName ?? key,
            artistKey: item.artistKey,
            affinity: profile.albums.value(for: key, at: now),
            confidence: profile.albums.confidence(for: key, at: now),
            observations: entry?.observations ?? 0,
            sequentialStrength: profile.albums.value(for: key, at: now)
        )
    }

    /// Tracks the caller actually observed for one album, in the order
    /// they were played. Only real album membership is used; the package
    /// never guesses which track belongs to an album it was not told about.
    public static func sequentialTracks(
        albumKey: String,
        observed: [MusicItem],
        profile: UserMusicProfile,
        limit: Int = 20
    ) -> [String] {
        guard !albumKey.isEmpty else { return [] }
        return observed
            .filter { $0.albumKey == albumKey && profile.playCounts[$0.id, default: 0] > 0 }
            .map(\.id)
            .prefix(max(0, limit))
            .map { $0 }
    }

    /// Albums the user re-returns to, for album recommendations.
    public static func topAlbums(
        profile: UserMusicProfile,
        now: Date = Date(),
        limit: Int = 15
    ) -> [AlbumIntelligence] {
        profile.albums.entries
            .compactMap { entry -> AlbumIntelligence? in
                guard entry.value.observations > 0 else { return nil }
                return AlbumIntelligence(
                    key: entry.key,
                    displayName: entry.key,
                    artistKey: "",
                    affinity: profile.albums.value(for: entry.key, at: now),
                    confidence: profile.albums.confidence(for: entry.key, at: now),
                    observations: entry.value.observations,
                    sequentialStrength: profile.albums.value(for: entry.key, at: now)
                )
            }
            .filter { $0.affinity > 0.05 }
            .sorted { $0.affinity > $1.affinity }
            .prefix(max(0, limit))
            .map { $0 }
    }
}
