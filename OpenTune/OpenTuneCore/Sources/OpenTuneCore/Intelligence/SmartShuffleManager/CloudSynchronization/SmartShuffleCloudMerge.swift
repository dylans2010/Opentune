import Foundation

/// Merging of two devices' Smart Shuffle documents. Preferences follow the
/// most recently written document; avoid rules are the union (a rule once made
/// on either device is honoured), while recommendation exposures keep the
/// newest timestamp so a suggestion is not repeated after a round trip.
public enum SmartShuffleCloudMerge {
    public static func merge(
        local: SmartShufflePortableState,
        remote: SmartShufflePortableState
    ) -> SmartShufflePortableState {
        let remoteIsNewer = remote.updatedAt > local.updatedAt
        let prefs = remoteIsNewer ? remote.preferences : local.preferences
        let learned = mergeLearned(local: local.learned, remote: remote.learned)
        return SmartShufflePortableState(
            preferences: prefs,
            learned: learned,
            updatedAt: max(local.updatedAt, remote.updatedAt)
        )
    }

    public static func mergeLearned(
        local: SmartShuffleLearnedState,
        remote: SmartShuffleLearnedState
    ) -> SmartShuffleLearnedState {
        var exposed = local.exposedRecommendationIds
        for (id, date) in remote.exposedRecommendationIds {
            if let existing = exposed[id] {
                exposed[id] = max(existing, date)
            } else {
                exposed[id] = date
            }
        }
        var skips = local.skipCounts
        for (id, count) in remote.skipCounts {
            skips[id] = max(skips[id] ?? 0, count)
        }
        var completions = local.completionCounts
        for (id, count) in remote.completionCounts {
            completions[id] = max(completions[id] ?? 0, count)
        }
        var merged = SmartShuffleLearnedState(
            avoidedSongIds: local.avoidedSongIds.union(remote.avoidedSongIds),
            avoidedArtistKeys: local.avoidedArtistKeys.union(remote.avoidedArtistKeys),
            rejectedSongIds: local.rejectedSongIds.union(remote.rejectedSongIds),
            exposedRecommendationIds: exposed,
            skipCounts: skips,
            completionCounts: completions,
            updatedAt: max(local.updatedAt, remote.updatedAt),
            revision: max(local.revision, remote.revision)
        )
        merged.trim()
        return merged
    }
}
