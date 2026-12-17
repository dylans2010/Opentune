import Foundation

/// Feedback on generations and individual tracks. Session feedback adjusts the
/// current generation session only; persistent feedback flows into Music Memory
/// as small preference nudges. Learned preferences never override explicit
/// instructions — the constraint engine re-validates everything regardless.
public enum MIEFeedbackManager {
    /// Coarse feedback kinds offered in the UI.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case wrongArtist
        case wrongGenre
        case wrongMood
        case wrongLanguage
        case wrongFeaturedArtist
        case poorSequencing
        case tooRepetitive
        case tooFamiliar
        case tooObscure
        case doesNotMatchPrompt
        case alreadyHeard
        case notInterested
    }

    /// Records feedback for a single track.
    /// - Session-level kinds adjust ranking within the session.
    /// - Persistent kinds nudge Music Memory (liked/disliked signals).
    public static func record(
        _ kind: Kind,
        for song: Song,
        in session: MIEGenerationSession?,
        at date: Date = Date()
    ) async {
        if let session {
            await session.recordTrackFeedback(songID: song.videoId, kind: kind)
        }
        switch kind {
        case .notInterested, .wrongArtist, .wrongGenre, .wrongMood, .wrongLanguage, .wrongFeaturedArtist, .doesNotMatchPrompt:
            await MusicMemoryStore.shared.setFeedback(-1, for: song, at: date)
        case .tooFamiliar, .alreadyHeard:
            // Familiarity complaints reduce repetition, not taste: a small
            // negative signal keeps the artist but favours other tracks.
            await MusicMemoryStore.shared.setFeedback(-1, for: song, at: date)
        case .tooObscure, .poorSequencing, .tooRepetitive:
            break // sequencing/repetition feedback shapes the session only
        }
    }

    /// Records feedback on a whole generation.
    public static func recordGeneration(_ kind: Kind, session: MIEGenerationSession?, at date: Date = Date()) async {
        await session?.recordGenerationFeedback(kind, at: date)
    }
}
