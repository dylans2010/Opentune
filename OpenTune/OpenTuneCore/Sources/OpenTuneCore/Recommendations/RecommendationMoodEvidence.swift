import Foundation

/// Decides whether a mood may influence otherwise open-ended recommendations.
/// Time of day alone is not taste evidence: calm, study, lo-fi, workout and
/// similar music may steer recommendations only when the current listening
/// context or real positive listening history already contains that language.
public enum RecommendationMoodEvidence {
    public static func allowsImplicitMood(
        _ kind: MoodStationKind,
        memory: MusicMemorySnapshot,
        contextSongs: [Song] = []
    ) -> Bool {
        if contextSongs.contains(where: { matches(kind, song: $0) }) { return true }
        guard memory.isEnabled else { return false }
        return memory.tracks.values.contains { track in
            guard track.feedback >= 0 else { return false }
            guard track.plays > 0 || track.completions > 0 || track.isLiked else { return false }
            return matches(kind, song: track.song)
        }
    }

    public static func matches(_ kind: MoodStationKind, song: Song) -> Bool {
        let text = IntelligenceText.songText(song)
        let phrases = evidencePhrases(for: kind)
            .map(IntelligenceText.normalized)
            .filter { !$0.isEmpty }
        return IntelligenceText.hits(phrases, inPadded: text) > 0
    }

    private static func evidencePhrases(for kind: MoodStationKind) -> [String] {
        switch kind {
        case .lateNight:
            return ["late night", "midnight", "after hours", "night", "lo fi", "lofi"]
        case .focus:
            return ["focus", "concentration", "deep work", "study", "studying", "lo fi", "lofi", "instrumental"]
        case .workout:
            return ["workout", "work out", "gym", "running", "cardio", "training", "exercise"]
        case .relax:
            return ["relax", "relaxing", "calm", "sleep", "sleepy", "lullaby", "wind down", "peaceful", "soothing"]
        case .energy:
            return ["upbeat", "high energy", "energetic", "hype", "party", "feel good"]
        case .chill:
            return ["chill", "chilled", "chillout", "laid back", "easy going", "mellow", "downtempo", "lo fi", "lofi"]
        case .discovery:
            return []
        }
    }
}
