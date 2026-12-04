import Foundation

/// Learns what the user does not want. Only reliable evidence is used:
/// repeated early skips, explicit dislikes, rejected recommendations and
/// consistently rejected genres. Explicit exclusions always win over
/// inferred ones, and a temporary rejection is never permanent.
public struct NegativeLearningSystem: Sendable {
    public init() {}

    /// Penalty in [0, 1] for a candidate. Zero means "no reliable
    /// negative evidence", not "positive".
    public func penalty(
        for item: MusicItem,
        profile: UserMusicProfile,
        explicitlyExcluded: Set<String> = [],
        now: Date = Date()
    ) -> Double {
        if explicitlyExcluded.contains(item.id) { return 1 }
        var penalty = 0.0
        let playCount = profile.playCounts[item.id, default: 0]
        let skipCount = profile.skipCounts[item.id, default: 0]
        if playCount + skipCount >= 3 {
            penalty = max(penalty, AffinityMath.skipRate(plays: playCount, skips: skipCount))
        }
        let trackAffinity = profile.tracks.value(for: item.id, at: now)
        let trackConfidence = profile.tracks.confidence(for: item.id, at: now)
        if trackAffinity < -0.2 && trackConfidence > 0.3 {
            penalty = max(penalty, min(1, -trackAffinity * 0.8))
        }
        let artistAffinity = profile.artists.value(for: item.artistKey, at: now)
        let artistConfidence = profile.artists.confidence(for: item.artistKey, at: now)
        if artistAffinity < -0.3 && artistConfidence > 0.35 {
            penalty = max(penalty, min(0.8, -artistAffinity * 0.7))
        }
        let genreAffinity = profile.genres.value(for: item.genreKey, at: now)
        let genreConfidence = profile.genres.confidence(for: item.genreKey, at: now)
        if genreAffinity < -0.3 && genreConfidence > 0.4 {
            penalty = max(penalty, min(0.9, -genreAffinity * 0.8))
        }
        return AffinityMath.clamp(penalty, 0, 1)
    }

    /// A candidate is excluded only for explicit exclusions or a
    /// confident negative affinity, never for one skip.
    public func isExcluded(
        _ item: MusicItem,
        profile: UserMusicProfile,
        explicitlyExcluded: Set<String> = [],
        now: Date = Date()
    ) -> Bool {
        if explicitlyExcluded.contains(item.id) { return true }
        let candidates = [
            (profile.tracks.value(for: item.id, at: now), profile.tracks.confidence(for: item.id, at: now)),
            (profile.artists.value(for: item.artistKey, at: now), profile.artists.confidence(for: item.artistKey, at: now)),
            (profile.genres.value(for: item.genreKey, at: now), profile.genres.confidence(for: item.genreKey, at: now)),
        ]
        return candidates.contains { $0.0 <= -0.6 && $0.1 >= 0.5 }
    }

    /// A rejection is temporary unless it has been observed enough times
    /// to be confident: this is what keeps a bad session from blacklisting
    /// a favourite.
    public func isPermanentRejection(
        _ item: MusicItem,
        profile: UserMusicProfile,
        now: Date = Date()
    ) -> Bool {
        let entry = profile.tracks.entries[item.id]
        guard let entry, entry.observations >= 3 else { return false }
        return profile.tracks.value(for: item.id, at: now) <= -0.4
    }
}
