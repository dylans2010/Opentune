// LOCAL ONLY: everything in this file stays on the device. A recommendation
// context carries only the seed song, the songs in the current playlist, and
// the ids to exclude. It never carries raw listening history, play counts,
// likes, or skips, and it is never sent anywhere: catalog lookups built from
// it send plain song/artist/genre strings through the existing catalog paths.

import Foundation

/// The sanitized input every recommendation engine receives.
///
/// Engines get only what they need to suggest a next song: the song that is
/// playing now, the songs around it in the current playlist, and the ids that
/// must not come back. They never see raw listening history, play counts,
/// likes, or skips — taste is applied by `MusicRecommendationsSystem` from a
/// locally built `ListeningTasteProfile`, never by handing history to an engine.
public struct RecommendationContext: Sendable {
    /// The song playing now. Recommendations are continuations of this song.
    public var seedSong: Song
    /// The songs in the current playlist, in order. May be empty.
    public var playlistSongs: [Song]
    /// Video ids that must never be recommended (already played, skipped,
    /// already queued, or otherwise excluded by the caller).
    public var excludedVideoIds: Set<String>

    public init(seedSong: Song, playlistSongs: [Song], excludedVideoIds: Set<String>) {
        self.seedSong = seedSong
        self.playlistSongs = playlistSongs
        self.excludedVideoIds = excludedVideoIds
    }

    /// Builds the context for the song that just started playing.
    ///
    /// - Parameters:
    ///   - seed: The song that just started.
    ///   - playlist: The songs in the current playlist, if one is playing.
    ///   - excluded: Video ids that must not be recommended. Callers should
    ///     include already-played and already-queued ids here.
    public static func current(seed: Song, playlist: [Song], excluded: Set<String>) -> RecommendationContext {
        RecommendationContext(seedSong: seed, playlistSongs: playlist, excludedVideoIds: excluded)
    }
}
