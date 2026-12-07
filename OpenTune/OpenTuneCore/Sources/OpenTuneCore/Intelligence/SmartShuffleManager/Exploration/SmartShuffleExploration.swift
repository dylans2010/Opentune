import Foundation

/// Controlled exploration. Smart Shuffle is seeded per queue build, so the same
/// state produces the same order, but a fresh build is not a carbon copy of the
/// last one. The nudge is small enough that a strongly preferred song still wins.
public enum SmartShuffleExploration {
    public static func noise(seed: UInt64, id: String) -> Double {
        var hash = seed ^ 0x9E37_79B9_7F4A_7C15
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x1000_0000_01B3
        }
        hash ^= hash >> 33
        hash = hash &* 0xFF51_AFD7_ED55_8CCD
        hash ^= hash >> 33
        return Double(hash % 1_000) / 1_000
    }

    /// Applies the exploration term in place before diversity scheduling. The
    /// adjustment is deliberately bounded; it can reorder close calls, not
    /// overturn a clear preference.
    public static func apply(
        _ ranked: [SmartShuffleRankedCandidate],
        seed: UInt64,
        preferences: SmartShufflePreferences,
        session: SmartShuffleSession,
        coldStart: Bool
    ) -> [SmartShuffleRankedCandidate] {
        guard ranked.count > 1 else { return ranked }
        let baseAmplitude = 0.012 + 0.05 * preferences.discovery
        let coldStartFactor = coldStart ? 1.5 : 1.0
        let sessionFactor = 1 - 0.5 * max(0, session.familiarityBias)
        var adjusted = ranked
        for index in adjusted.indices {
            let candidate = adjusted[index].candidate
            let novelty = 1 - candidate.signals.familiarity
            let amplitude = baseAmplitude * (0.5 + novelty) * coldStartFactor * sessionFactor
            let nudge = (noise(seed: seed, id: candidate.song.videoId) - 0.5) * 2 * amplitude
            adjusted[index].score.total += nudge
        }
        adjusted.sort {
            if abs($0.score.total - $1.score.total) > 1e-9 { return $0.score.total > $1.score.total }
            return $0.candidate.song.videoId < $1.candidate.song.videoId
        }
        return adjusted
    }
}
