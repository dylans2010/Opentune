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
    /// How often this user played the album's tracks back to back, in
    /// [0, 1]. Independent of `affinity`: a well-liked album can be
    /// listened to in isolation, and a weaker one can be played through.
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
        self.sequentialStrength = sequentialStrength.isFinite
            ? AffinityMath.clamp(sequentialStrength, 0, 1)
            : 0
    }
}

public enum AlbumIntelligenceSystem {
    public static func describe(
        item: MusicItem,
        profile: UserMusicProfile,
        observed: [MusicItem] = [],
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
            sequentialStrength: sequentialStrength(
                albumKey: key,
                observed: observed,
                profile: profile
            )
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

    /// Fraction of the user's observed album transitions that were
    /// back-to-back within the album, in [0, 1]. 0 means the order is
    /// unknown (no observed history), not that the album is unsequenced.
    public static func sequentialStrength(
        albumKey: String,
        observed: [MusicItem],
        profile: UserMusicProfile
    ) -> Double {
        guard !albumKey.isEmpty else { return 0 }
        let albumObservations = observed.filter { $0.albumKey == albumKey }
        guard albumObservations.count >= 2 else { return 0 }
        var transitions = 0
        for index in 1..<observed.count where observed[index - 1].albumKey == albumKey
            && observed[index].albumKey == albumKey
            && profile.playCounts[observed[index].id, default: 0] > 0 {
            transitions += 1
        }
        let possible = observed.count - 1
        guard possible > 0 else { return 0 }
        return AffinityMath.clamp(Double(transitions) / Double(possible), 0, 1)
    }

    /// Albums the user returns to, for album recommendations. Display
    /// metadata comes from the catalog when the caller provides it;
    /// otherwise the stored album key is shown as-is rather than a
    /// fabricated name.
    public static func topAlbums(
        profile: UserMusicProfile,
        catalog: [MusicItem] = [],
        now: Date = Date(),
        limit: Int = 15
    ) -> [AlbumIntelligence] {
        var byKey: [String: MusicItem] = [:]
        for item in catalog where !item.albumKey.isEmpty && byKey[item.albumKey] == nil {
            byKey[item.albumKey] = item
        }
        return profile.albums.entries
            .compactMap { entry -> AlbumIntelligence? in
                guard entry.value.observations > 0 else { return nil }
                let item = byKey[entry.key]
                return AlbumIntelligence(
                    key: entry.key,
                    displayName: item?.albumName ?? entry.key,
                    artistKey: item?.artistKey ?? "",
                    affinity: profile.albums.value(for: entry.key, at: now),
                    confidence: profile.albums.confidence(for: entry.key, at: now),
                    observations: entry.value.observations,
                    sequentialStrength: 0
                )
            }
            .filter { $0.affinity > 0.05 }
            .sorted {
                if $0.affinity != $1.affinity { return $0.affinity > $1.affinity }
                return $0.key < $1.key
            }
            .prefix(max(0, limit))
            .map { $0 }
    }
}
