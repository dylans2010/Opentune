import Foundation

/// Feedback is processed here instead of in the manager so the exact reaction
/// to each playback event is testable and shared by every caller.
public enum SmartShuffleFeedbackKind: String, Codable, Hashable, Sendable {
    case started
    case completed
    case skipped
    case earlySkipped
    case replayed
    case favorited
    case unfavorited
    case rejected
    case removedFromQueue
    case manualSelection
}

public struct SmartShuffleFeedbackEvent: Sendable {
    public var kind: SmartShuffleFeedbackKind
    public var song: Song
    public var energy: Double?
    public var at: Date

    public init(kind: SmartShuffleFeedbackKind, song: Song, energy: Double? = nil, at: Date = Date()) {
        self.kind = kind
        self.song = song
        self.energy = energy
        self.at = at
    }
}

public enum SmartShuffleFeedback {
    /// Updates session state and the portable learned state. A single skip is
    /// treated as a session signal (and a short cooldown), never as a permanent
    /// dislike; only an explicit rejection avoids a song or artist.
    public static func apply(
        _ event: SmartShuffleFeedbackEvent,
        session: inout SmartShuffleSession,
        learned: inout SmartShuffleLearnedState,
        preferences: SmartShufflePreferences
    ) {
        let songId = event.song.videoId
        let artistKey = MusicMemorySnapshot.artistKey(for: event.song)
        let adaptation = preferences.sessionAdaptation

        switch event.kind {
        case .started:
            session.recordPlayback(song: event.song, energy: event.energy, at: event.at)
        case .completed:
            session.recordCompletion(adaptation: adaptation)
            session.recordCompletedSong(event.song)
            session.skippedSongIds.remove(songId)
            learned.completionCounts[songId, default: 0] += 1
        case .skipped:
            session.recordSkip(early: false, adaptation: adaptation)
            session.skippedSongIds.insert(songId)
            learned.skipCounts[songId, default: 0] += 1
        case .earlySkipped:
            session.recordSkip(early: true, adaptation: adaptation)
            session.skippedSongIds.insert(songId)
            learned.skipCounts[songId, default: 0] += 1
        case .replayed:
            // An intentional replay is a strong positive signal and overrides
            // the cooldown for this song within the sitting.
            session.recordCompletedSong(event.song)
            session.skippedSongIds.remove(songId)
            learned.skipCounts[songId] = 0
            learned.avoidedSongIds.remove(songId)
        case .favorited:
            learned.avoidedSongIds.remove(songId)
            learned.avoidedArtistKeys.remove(artistKey)
        case .unfavorited:
            learned.skipCounts.removeValue(forKey: songId)
        case .rejected:
            learned.rejectedSongIds.insert(songId)
            learned.avoidedSongIds.insert(songId)
            session.rejectedSongIds.insert(songId)
        case .removedFromQueue:
            learned.rejectedSongIds.insert(songId)
            session.rejectedSongIds.insert(songId)
        case .manualSelection:
            // Choosing a song by hand means the listener wants it now; take it
            // off cooldown rather than fighting the decision.
            learned.avoidedSongIds.remove(songId)
            session.skippedSongIds.remove(songId)
        }

        learned.trim()
        learned.updatedAt = event.at
        learned.revision += 1
    }
}
