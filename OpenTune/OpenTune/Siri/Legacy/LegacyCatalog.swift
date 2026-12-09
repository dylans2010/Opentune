import AppIntents
import Foundation

// Directory entries for the intents that have shipped since iOS 26. Their type names, parameters
// and entity identifiers are a public contract with saved shortcuts and are unchanged.

extension PlayPauseIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            PlayPauseIntent.self, .playback, "playpause.fill",
            examples: ["Play or pause Listenify", "Toggle playback in Listenify"],
            minimumOS: "26.0", keywords: ["toggle", "play", "pause"]
        )
    }
}

extension PausePlaybackIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            PausePlaybackIntent.self, .playback, "pause.fill",
            examples: ["Pause Listenify"],
            minimumOS: "26.0", keywords: ["pause"]
        )
    }
}

extension ResumePlaybackIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            ResumePlaybackIntent.self, .playback, "play.fill",
            examples: ["Resume my music in Listenify", "Continue playing in Listenify"],
            minimumOS: "26.0", keywords: ["resume", "continue"]
        )
    }
}

extension NextTrackIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            NextTrackIntent.self, .playback, "forward.fill",
            examples: ["Skip to the next song in Listenify", "Next track in Listenify"],
            minimumOS: "26.0", keywords: ["next", "skip"]
        )
    }
}

extension PreviousTrackIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            PreviousTrackIntent.self, .playback, "backward.fill",
            examples: ["Go back to the previous song in Listenify", "Previous track in Listenify"],
            minimumOS: "26.0", keywords: ["previous", "back"]
        )
    }
}

extension PlayFavoritesIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            PlayFavoritesIntent.self, .playback, "heart.fill",
            examples: ["Play my favorites in Listenify", "Play liked songs in Listenify"],
            content: ["Liked Songs"], features: [.likedSongs],
            minimumOS: "26.0", keywords: ["favorites", "liked"]
        )
    }
}

extension StartShuffleIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            StartShuffleIntent.self, .smartShuffle, "shuffle",
            examples: ["Shuffle my music in Listenify", "Shuffle library in Listenify"],
            content: ["The queue, or the whole library when nothing is queued"],
            minimumOS: "26.0", keywords: ["shuffle", "library"]
        )
    }
}

extension PlayPlaylistIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            PlayPlaylistIntent.self, .playback, "music.note.list",
            examples: ["Play my Late Night playlist in Listenify", "Play a playlist in Listenify"],
            parameters: [
                .required("Playlist", "One of your playlists."),
                .optional("Shuffle", "Shuffle the playlist. Off by default."),
            ],
            content: ["Playlists"], features: [.playlists],
            minimumOS: "26.0", keywords: ["playlist"]
        )
    }
}

extension PlaySongIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            PlaySongIntent.self, .playback, "music.note",
            examples: ["Play a song in Listenify"],
            parameters: [.required("Song", "A song from your library.")],
            content: ["Songs"],
            minimumOS: "26.0", keywords: ["song"]
        )
    }
}

extension StartRadioIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            StartRadioIntent.self, .recommendations, "dot.radiowaves.left.and.right",
            examples: ["Start radio in Listenify", "Play radio in Listenify"],
            parameters: [.optional("Song", "The song to build the station from. Uses the song playing now when empty.")],
            content: ["Songs"], features: [.radio],
            minimumOS: "26.0", keywords: ["radio", "similar", "station"]
        )
    }
}

extension SearchLibraryIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            SearchLibraryIntent.self, .search, "magnifyingglass",
            examples: ["Search in Listenify", "Search Listenify"],
            parameters: [.required("Query", "What to search for.")],
            features: [.search], foreground: true,
            minimumOS: "26.0", keywords: ["search", "find"]
        )
    }
}

extension SetSleepTimerIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            SetSleepTimerIntent.self, .playback, "moon.zzz.fill",
            examples: ["Set sleep timer in Listenify", "Stop Listenify in 20 minutes", "Turn off the sleep timer in Listenify"],
            parameters: [.required("Minutes", "Minutes until playback pauses. Zero turns the timer off.")],
            features: [.sleepTimer],
            minimumOS: "26.0", keywords: ["sleep", "timer"]
        )
    }
}

extension OpenNowPlayingIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            OpenNowPlayingIntent.self, .navigation, "play.rectangle",
            examples: ["Open Now Playing in Listenify"],
            foreground: true,
            minimumOS: "26.0", keywords: ["now playing", "player"]
        )
    }
}

extension OpenLyricsIntent: SiriCataloguedIntent {
    static var catalog: SiriActionDescriptor {
        SiriActionDescriptor(
            OpenLyricsIntent.self, .lyrics, "quote.bubble",
            examples: ["Show lyrics in Listenify", "Open lyrics in Listenify"],
            content: ["The song playing now"], features: [.lyrics], foreground: true,
            minimumOS: "26.0", keywords: ["lyrics", "words"]
        )
    }
}
