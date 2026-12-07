import Foundation

/// Repetition prevention works with cooldowns, not permanent exclusion: a
/// favourite played ten times still appears in the queue, just not immediately
/// after the last play or next to another copy of itself.
public enum SmartShuffleRepetitionPrevention {
    public static func penalty(
        _ candidate: SmartShuffleCandidate,
        request: SmartShuffleRequest
    ) -> Double {
        let signals = candidate.signals
        let session = request.session
        let prefs = request.preferences
        let now = request.now
        var penalty = 0.0

        if request.learned.avoidedSongIds.contains(candidate.song.videoId) { return 1 }
        if request.learned.avoidedArtistKeys.contains(MusicMemorySnapshot.artistKey(for: candidate.song)) {
            penalty = max(penalty, 0.85)
        }
        if session.rejectedSongIds.contains(candidate.song.videoId) { return 1 }

        if candidate.origin == .recommendation,
           request.learned.wasExposed(
               candidate.song.videoId,
               within: SmartShuffleConfiguration.recommendationExposureCooldown,
               now: now
           ) {
            penalty = max(penalty, 0.9)
        }

        if session.playedSongIds.contains(candidate.song.videoId) {
            penalty = max(penalty, 0.9)
        }

        let window = prefs.repetitionWindow * 3_600
        if window > 0, let lastPlayed = signals.lastPlayedAt {
            let age = now.timeIntervalSince(lastPlayed)
            if age >= 0, age < window {
                let proximity = 1 - age / window
                penalty = max(penalty, 0.25 + 0.6 * proximity)
            }
        }

        if prefs.avoidRecentlyPlayed, session.skippedSongIds.contains(candidate.song.videoId) {
            penalty = max(penalty, 0.95)
        }
        if let lastSkipped = signals.lastSkippedAt {
            let cooldown = SmartShuffleConfiguration.skipCooldownHours * 3_600
            let age = now.timeIntervalSince(lastSkipped)
            if age >= 0, age < cooldown {
                let proximity = 1 - age / cooldown
                penalty = max(penalty, 0.4 + 0.5 * proximity)
            }
        }

        // An artist already played in this sitting should not lead the next
        // block; diversity scheduling adds the sharper run limits.
        let artist = MusicMemorySnapshot.artistKey(for: candidate.song)
        let playedArtistCount = session.playedArtistKeys.suffix(8).filter { $0 == artist }.count
        if playedArtistCount >= 2 {
            penalty = max(penalty, min(0.8, 0.3 + 0.18 * Double(playedArtistCount)))
        }

        if let lastPlayed = signals.lastPlayedAt, now.timeIntervalSince(lastPlayed) < 0
            || (signals.lastSkippedAt.map { now.timeIntervalSince($0) < 0 } ?? false) {
            // Clock skew or a future timestamp: do not trust the cooldown.
            penalty = max(penalty, 0.3)
        }

        return penalty.clamped01
    }
}
