import AppIntents
import Foundation
import OpenTuneCore

// Apple-defined audio schemas. Siri and Apple Intelligence handle these natively, so they are not
// tools; the schema fixes each intent's parameters and result.

@available(iOS 27.0, *)
@AppIntent(schema: .audio.playAudio)
struct PlayListenifyAudioIntent: SiriCataloguedIntent {
    var audioEntity: ListenifyAudioItem
    var playbackAttributes: Set<ListenifyPlaybackAttribute>
    var warmupAudioQueueResult: ListenifyWarmupAudioQueueResult?
    var queueLocation: ListenifyQueueLocation?

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        _ = try await siri.run(Self.catalog.id) {
            try await $0.play(audioEntity, attributes: playbackAttributes, queueLocation: queueLocation)
        }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        PlayListenifyAudioIntent.self, .playback, "play.circle.fill",
        examples: [
            "Play Blinding Lights in Listenify",
            "Play Blinding Lights by The Weeknd in Listenify",
            "Play the album After Hours in Listenify",
            "Play music by The Weeknd in Listenify",
            "Shuffle my Late Night playlist in Listenify",
            "Play this album",
        ],
        parameters: [
            .required("Audio Item", "A song, album, artist, playlist, mix, radio station or mood station."),
            .optional("Playback Attributes", "Shuffle and repeat."),
            .optional("Queue Location", "Play next or play last instead of replacing the queue."),
        ],
        content: ["Songs", "Albums", "Artists", "Playlists", "Mixes", "Radio stations", "Mood Stations"],
        schema: "audio.playAudio",
        keywords: ["play", "song", "album", "artist", "playlist", "shuffle", "queue", "play next"]
    )
}

@available(iOS 27.0, *)
@AppIntent(schema: .audio.addToLibrary)
struct AddListenifyAudioToLibraryIntent: SiriCataloguedIntent {
    var audioEntity: ListenifyAudioItem

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        _ = try await siri.run(Self.catalog.id) { try await $0.addToLibrary(audioEntity) }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        AddListenifyAudioToLibraryIntent.self, .library, "plus.circle",
        examples: [
            "Add this song to my library in Listenify",
            "Add the album After Hours to my Listenify library",
            "Save this station in Listenify",
        ],
        parameters: [.required("Audio Item", "The song, album, artist, mix or radio station to save.")],
        content: ["Songs", "Albums", "Artists", "Mixes", "Radio stations"],
        schema: "audio.addToLibrary",
        keywords: ["save", "add", "library", "follow"]
    )
}

@available(iOS 27.0, *)
@AppIntent(schema: .audio.addToPlaylist)
struct AddListenifyAudioToPlaylistIntent: SiriCataloguedIntent {
    var audioEntity: ListenifyAudioItem
    var playlist: ListenifyPlaylist

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        _ = try await siri.run(Self.catalog.id) { manager in
            guard let content = try await manager.content(of: audioEntity) else {
                throw SiriError.nothingMatched(String(localized: "songs to add: stations can't be added to a playlist"))
            }
            return try manager.add(content.songs, to: playlist).added
        }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        AddListenifyAudioToPlaylistIntent.self, .playlists, "text.badge.plus",
        examples: [
            "Add this song to my Gym playlist in Listenify",
            "Add the album After Hours to my Late Night playlist in Listenify",
            "Add Blinding Lights to Midnight Drive in Listenify",
        ],
        parameters: [
            .required("Audio Item", "A song, album, artist's songs, playlist or mix."),
            .required("Playlist", "The playlist to add to."),
        ],
        content: ["Songs", "Albums", "Artists", "Playlists", "Mixes"],
        features: [.playlists],
        schema: "audio.addToPlaylist",
        keywords: ["add", "playlist"]
    )
}

@available(iOS 27.0, *)
@AppIntent(schema: .audio.createStation)
struct CreateListenifyStationIntent: SiriCataloguedIntent {
    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        _ = try await siri.run(Self.catalog.id) { try await $0.createStationFromNowPlaying() }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyStationIntent.self, .recommendations, "dot.radiowaves.left.and.right",
        examples: [
            "Create a station from this song in Listenify",
            "Play more music like this in Listenify",
        ],
        content: ["The song playing now"],
        features: [.radio],
        schema: "audio.createStation",
        keywords: ["station", "radio", "similar", "more like this"]
    )
}

@available(iOS 27.0, *)
@AppIntent(schema: .audio.updateAudioAffinity)
struct UpdateListenifyAudioAffinityIntent: SiriCataloguedIntent {
    var affinityState: ListenifyAffinity
    var target: ListenifyAudioItem

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult {
        _ = try await siri.run(Self.catalog.id) { try await $0.setAffinity(affinityState, for: target) }
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        UpdateListenifyAudioAffinityIntent.self, .library, "heart",
        examples: [
            "Add this song to my favorites in Listenify",
            "Like this song in Listenify",
            "I don't like this song in Listenify",
            "Unlike Blinding Lights in Listenify",
        ],
        parameters: [
            .required("Affinity State", "Like, dislike, or remove the rating."),
            .required("Target", "The song, album, artist, playlist or radio station to rate."),
        ],
        content: ["Songs", "Albums", "Artists", "Playlists", "Radio stations"],
        features: [.likedSongs],
        schema: "audio.updateAudioAffinity",
        keywords: ["like", "favorite", "favourite", "love", "dislike", "unlike"]
    )
}

@available(iOS 27.0, *)
@AppIntent(schema: .system.searchInApp)
struct SearchListenifyIntent: SiriCataloguedIntent {
    static let searchScopes: [StringSearchScope] = [.general]

    var criteria: StringSearchCriteria

    @MainActor
    func perform() async throws -> some IntentResult {
        guard FeatureFlags.isEnabled(FeatureFlags.search) else {
            throw SiriError.featureUnavailable(String(localized: "Search"))
        }
        AppPlaybackBridge.shared.openSearch(query: criteria.term)
        return .result()
    }

    static let catalog = SiriActionDescriptor(
        SearchListenifyIntent.self, .search, "magnifyingglass",
        examples: [
            "Search Listenify for The Weeknd",
            "Find songs by The Weeknd in Listenify",
            "Search for lo-fi in Listenify",
        ],
        parameters: [.required("Text", "What to search for: a song, artist, album, playlist, genre, mood or lyric.")],
        content: ["Songs", "Artists", "Albums", "Playlists", "Lyrics the app has indexed"],
        features: [.search],
        foreground: true,
        schema: "system.searchInApp",
        keywords: ["search", "find", "look up", "genre", "mood", "lyrics"]
    )
}
