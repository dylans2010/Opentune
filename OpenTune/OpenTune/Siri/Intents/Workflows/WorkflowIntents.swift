import AppIntents
import Foundation

@available(iOS 27.0, *)
struct GenerateSavePlayListenifyPlaylistWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Generate, Save and Play Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Generates a playlist of real songs from a description, saves it, then starts playback. If generation or saving fails, playback is not started and the partial playlist is removed.",
        categoryName: "Workflows",
        searchKeywords: ["generate and play", "make a playlist and play it", "compound playlist workflow"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Description", description: "What the playlist should sound like.")
    var prompt: String
    @Parameter(title: "Name", description: "Optional playlist name.")
    var name: String?
    @Parameter(title: "Shuffle", description: "Optional shuffle mode for playback.")
    var shuffle: ListenifyShuffleSetting?

    static var parameterSummary: some ParameterSummary {
        Summary("Generate, save and play a Listenify playlist of \(\.$prompt)") {
            \.$name
            \.$shuffle
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            manager.entity(try await manager.generatePlaylistAndPlay(prompt: prompt, name: name, shuffle: shuffle))
        }
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) songs and started playing it.")
    }

    static let catalog = SiriActionDescriptor(
        GenerateSavePlayListenifyPlaylistWorkflowIntent.self, .workflows, "play.rectangle.on.rectangle",
        examples: ["Make and play a workout playlist in Listenify", "Generate a relaxing playlist and start it in Listenify"],
        parameters: [.required("Description", "A mood, genre, artist, era or activity."), .optional("Name", "Playlist name."), .optional("Shuffle", "Off, Shuffle or Smart Shuffle.")],
        content: ["Generated playlists"], features: [.playlists, .generatePlaylist], keywords: ["workflow", "generate", "playlist", "play"]
    )
}

@available(iOS 27.0, *)
struct GenerateDownloadListenifyPlaylistWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Generate, Save and Download Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Generates a playlist of real songs from a description, saves it, and queues downloads for the songs that are not already offline. The dialog says how many downloads were newly queued.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Description", description: "What the playlist should sound like.")
    var prompt: String
    @Parameter(title: "Name", description: "Optional playlist name.")
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Generate, save and download a Listenify playlist of \(\.$prompt)") {
            \.$name
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let (playlist, queued) = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            let result = try await manager.generatePlaylistAndDownload(prompt: prompt, name: name)
            return (manager.entity(result.playlist), result.queuedDownloads)
        }
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) songs and queued \(queued) new downloads.")
    }

    static let catalog = SiriActionDescriptor(
        GenerateDownloadListenifyPlaylistWorkflowIntent.self, .workflows, "arrow.down.circle.dotted",
        examples: ["Generate an offline travel playlist in Listenify", "Make and download a focus playlist in Listenify"],
        parameters: [.required("Description", "A mood, genre, artist, era or activity."), .optional("Name", "Playlist name.")],
        content: ["Generated playlists", "Downloads"], features: [.playlists, .generatePlaylist, .downloads], keywords: ["workflow", "generate", "playlist", "download", "offline"]
    )
}

@available(iOS 27.0, *)
struct AddSongToPlaylistAndPlayNextWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Add Song to Playlist and Play Next"
    static let description: IntentDescription? = IntentDescription(
        "Adds a resolved song to a playlist, then places that exact song next in the playback queue. If adding fails, the queue is not changed.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song")
    var song: ListenifySong
    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$song) to \(\.$playlist) and play it next")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let (updated, added) = try await siri.run(Self.catalog.id) { manager in
            let result = try await manager.addSongToPlaylistAndPlayNext(songEntity: song, playlistEntity: playlist)
            return (manager.entity(result.playlist), result.added)
        }
        let addition = added == 0 ? "It was already in the playlist." : "It was added to the playlist."
        return .result(value: updated, dialog: "\(song.title) will play next. \(addition)")
    }

    static let catalog = SiriActionDescriptor(
        AddSongToPlaylistAndPlayNextWorkflowIntent.self, .workflows, "text.line.first.and.arrowtriangle.forward",
        examples: ["Add Starboy to my Late Night playlist and play it next in Listenify"],
        parameters: [.required("Song", "The exact song to use."), .required("Playlist", "One of your playlists.")],
        content: ["Songs", "Playlists"], features: [.playlists, .queue], keywords: ["workflow", "add", "playlist", "play next"]
    )
}

@available(iOS 27.0, *)
struct StartListenifyPlaylistDJWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Start DJ from Listenify Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Starts the Listenify DJ using a real playlist as the musical seed, optionally steering the session toward a mood.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist
    @Parameter(title: "Mood")
    var mood: ListenifyMood?

    static var parameterSummary: some ParameterSummary {
        Summary("Start a DJ session from \(\.$playlist)") {
            \.$mood
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let direction = try await siri.run(Self.catalog.id, exclusive: true) { try await $0.startPlaylistDJ(playlistEntity: playlist, mood: mood) }
        return .result(value: direction, dialog: "The DJ is playing a \(direction) session based on \(playlist.title).")
    }

    static let catalog = SiriActionDescriptor(
        StartListenifyPlaylistDJWorkflowIntent.self, .workflows, "sparkles.rectangle.stack",
        examples: ["Start a DJ session from my Late Night playlist in Listenify", "Start a workout DJ session from my Gym playlist in Listenify"],
        parameters: [.required("Playlist", "A playlist with songs."), .optional("Mood", "Late Night, Focus, Workout, Relax, Energy, Chill or Discovery.")],
        content: ["Playlists", "DJ sessions"], features: [.playlists, .dj], keywords: ["workflow", "DJ", "playlist", "mood"]
    )
}

@available(iOS 27.0, *)
struct CreateListenifyStatisticsPlaylistWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Create Playlist from Listenify Statistics"
    static let description: IntentDescription? = IntentDescription(
        "Creates a playlist from the person's real top songs for a listening period, with optional immediate playback.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Period")
    var period: ListenifyPeriod
    @Parameter(title: "Name")
    var name: String?
    @Parameter(title: "Song Limit", default: 50, inclusiveRange: (1, 200))
    var limit: Int
    @Parameter(title: "Play", default: false)
    var play: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Create a Listenify playlist from \(\.$period) statistics") {
            \.$name
            \.$limit
            \.$play
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            manager.entity(try await manager.createStatisticsPlaylist(period: period, name: name, limit: limit, play: play))
        }
        let playback = play ? " Playback has started." : ""
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) songs.\(playback)")
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyStatisticsPlaylistWorkflowIntent.self, .workflows, "chart.bar.doc.horizontal",
        examples: ["Create a playlist from my listening this year in Listenify", "Make and play a playlist of my top songs this month in Listenify"],
        parameters: [.required("Period", "A listening period."), .optional("Name", "Playlist name."), .optional("Song Limit", "Up to 200 songs."), .optional("Play", "Whether to start playback.")],
        content: ["Listening statistics", "Playlists"], features: [.statistics, .playlists], keywords: ["workflow", "statistics", "top songs", "playlist"]
    )
}

@available(iOS 27.0, *)
struct MergeDeduplicateListenifyPlaylistsWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Merge and Deduplicate Listenify Playlists"
    static let description: IntentDescription? = IntentDescription(
        "Merges two or more playlists into a new playlist and removes duplicate songs. The original playlists are not changed.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlists")
    var playlists: [ListenifyPlaylist]
    @Parameter(title: "Name")
    var name: String

    static var parameterSummary: some ParameterSummary {
        Summary("Merge and deduplicate \(\.$playlists) as \(\.$name)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let (playlist, removed) = try await siri.run(Self.catalog.id) { manager in
            let result = try await manager.mergeAndDeduplicatePlaylists(playlists, name: name)
            return (manager.entity(result.playlist), result.removedDuplicates)
        }
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) songs and removed \(removed) duplicates.")
    }

    static let catalog = SiriActionDescriptor(
        MergeDeduplicateListenifyPlaylistsWorkflowIntent.self, .workflows, "rectangle.on.rectangle.badge.plus",
        examples: ["Merge my Gym and Running playlists into Training in Listenify"],
        parameters: [.required("Playlists", "Two or more playlists."), .required("Name", "Name for the merged playlist.")],
        content: ["Playlists"], features: [.playlists], confirmation: false, keywords: ["workflow", "merge", "deduplicate", "playlist"]
    )
}

@available(iOS 27.0, *)
struct PrepareListenifyOfflineMusicWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Prepare Listenify Music for Offline Listening"
    static let description: IntentDescription? = IntentDescription(
        "Selects real music from a source such as favorites, listening history or recommendations, optionally saves it as a playlist, and queues downloads for songs that are not already offline.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Source")
    var source: ListenifyPlaylistSource
    @Parameter(title: "Name")
    var name: String?
    @Parameter(title: "Song Limit", default: 50, inclusiveRange: (1, 500))
    var limit: Int
    @Parameter(title: "Save Playlist", default: true)
    var savePlaylist: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Prepare \(\.$source) for offline listening in Listenify") {
            \.$name
            \.$limit
            \.$savePlaylist
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let (playlist, queued) = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            let result = try await manager.prepareOfflineMusic(source: source, name: name, limit: limit, savePlaylist: savePlaylist)
            return (result.playlist, result.queuedDownloads)
        }
        if let playlist {
            return .result(value: queued, dialog: "Saved \(playlist.name) and queued \(queued) new downloads.")
        }
        return .result(value: queued, dialog: "Queued \(queued) new downloads.")
    }

    static let catalog = SiriActionDescriptor(
        PrepareListenifyOfflineMusicWorkflowIntent.self, .workflows, "airplane.circle",
        examples: ["Prepare my favorites for offline travel in Listenify", "Download my recent listening for offline playback in Listenify"],
        parameters: [.required("Source", "Where the songs come from."), .optional("Name", "Playlist name."), .optional("Song Limit", "Up to 500 songs."), .optional("Save Playlist", "Whether to save the selection.")],
        content: ["Downloads", "Playlists"], features: [.downloads, .playlists], keywords: ["workflow", "offline", "travel", "download"]
    )
}

@available(iOS 27.0, *)
struct ApplyListenifyAudioAndPlayWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Apply Audio Setting and Play Music"
    static let description: IntentDescription? = IntentDescription(
        "Enables one real Listenify audio setting, then starts playback of a library collection with optional shuffling.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Audio Setting")
    var setting: ListenifyAudioSetting?
    @Parameter(title: "Collection")
    var collection: ListenifyLibraryCollection
    @Parameter(title: "Shuffle")
    var shuffle: ListenifyShuffleSetting?

    static var parameterSummary: some ParameterSummary {
        Summary("Apply \(\.$setting) and play \(\.$collection) in Listenify") {
            \.$shuffle
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let count = try await siri.run(Self.catalog.id) { try await $0.applyAudioAndPlay(setting: setting, collection: collection, shuffle: shuffle) }
        return .result(value: count, dialog: "Playing \(count) songs with the requested audio configuration.")
    }

    static let catalog = SiriActionDescriptor(
        ApplyListenifyAudioAndPlayWorkflowIntent.self, .workflows, "slider.horizontal.2.square.badge.arrow.down",
        examples: ["Turn on volume normalization and play my downloads in Listenify", "Enable AutoMix and shuffle my favorites in Listenify"],
        parameters: [.optional("Audio Setting", "A real audio setting to enable."), .required("Collection", "The collection to play."), .optional("Shuffle", "Off, Shuffle or Smart Shuffle.")],
        content: ["Audio settings", "Library collections"], features: [.audioEffects], keywords: ["workflow", "audio", "play", "shuffle"]
    )
}

@available(iOS 27.0, *)
struct CreateListenifyRediscoveryPlaylistWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Create Rediscovery Playlist in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Finds forgotten favorites using Listenify's real recommendation data, saves them as a playlist, and can start them with Smart Shuffle.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Name")
    var name: String?
    @Parameter(title: "Song Limit", default: 50, inclusiveRange: (1, 200))
    var limit: Int
    @Parameter(title: "Play", default: false)
    var play: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Create a rediscovery playlist in Listenify") {
            \.$name
            \.$limit
            \.$play
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            manager.entity(try await manager.createRediscoveryPlaylist(name: name, limit: limit, play: play))
        }
        let playback = play ? " Playback has started with Smart Shuffle." : ""
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) rediscovered songs.\(playback)")
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyRediscoveryPlaylistWorkflowIntent.self, .workflows, "clock.arrow.circlepath",
        examples: ["Find forgotten favorites and make a rediscovery playlist in Listenify"],
        parameters: [.optional("Name", "Playlist name."), .optional("Song Limit", "Up to 200 songs."), .optional("Play", "Whether to start playback.")],
        content: ["Recommendations", "Playlists"], features: [.rediscover, .playlists, .smartShuffle], keywords: ["workflow", "rediscover", "forgotten favorites"]
    )
}

@available(iOS 27.0, *)
struct CreateListenifyDurationPlaylistWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Create Listenify Playlist for a Duration"
    static let description: IntentDescription? = IntentDescription(
        "Creates a playlist from a real music source, adding songs until the requested listening duration is reached, and can start playback.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Source")
    var source: ListenifyPlaylistSource
    @Parameter(title: "Minutes", inclusiveRange: (5, 1440))
    var minutes: Int
    @Parameter(title: "Name")
    var name: String?
    @Parameter(title: "Play", default: false)
    var play: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Create a \(\.$minutes)-minute Listenify playlist from \(\.$source)") {
            \.$name
            \.$play
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            manager.entity(try await manager.createDurationPlaylist(source: source, minutes: minutes, name: name, play: play))
        }
        return .result(value: playlist, dialog: "Created \(playlist.title) with \(playlist.songCount) songs for about \(minutes) minutes.")
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyDurationPlaylistWorkflowIntent.self, .workflows, "timer.circle",
        examples: ["Create a 45-minute playlist from my favorites in Listenify", "Make a two-hour focus mix in Listenify"],
        parameters: [.required("Source", "Where candidate songs come from."), .required("Minutes", "Between 5 minutes and 24 hours."), .optional("Name", "Playlist name."), .optional("Play", "Whether to start playback.")],
        content: ["Playlists"], features: [.playlists], keywords: ["workflow", "duration", "playlist", "mix"]
    )
}

@available(iOS 27.0, *)
struct PrepareListenifyFavoritesOfflineWithLyricsWorkflowIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Prepare Favorite Music and Lyrics Offline"
    static let description: IntentDescription? = IntentDescription(
        "Queues downloads for liked songs and requests supported lyrics translations only when automatic lyrics translation is enabled. The result reports the number of newly queued downloads, not completed downloads.",
        categoryName: "Workflows"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song Limit", default: 100, inclusiveRange: (1, 500))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Prepare \(\.$limit) liked songs and their lyrics offline in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<Int> & ProvidesDialog {
        let (queued, lyricsEnabled) = try await siri.run(Self.catalog.id, exclusive: true) { try await $0.prepareFavoritesOfflineWithLyrics(limit: limit) }
        let lyrics = lyricsEnabled ? "Lyrics translation preparation was queued where translations were missing." : "Automatic lyrics translation is off, so lyrics were not prepared."
        return .result(value: queued, dialog: "Queued \(queued) new downloads. \(lyrics)")
    }

    static let catalog = SiriActionDescriptor(
        PrepareListenifyFavoritesOfflineWithLyricsWorkflowIntent.self, .workflows, "heart.text.square",
        examples: ["Download my favorite music and prepare translated lyrics in Listenify"],
        parameters: [.optional("Song Limit", "Up to 500 liked songs.")],
        content: ["Liked songs", "Downloads", "Lyrics"], features: [.likedSongs, .downloads, .lyrics], keywords: ["workflow", "favorites", "offline", "lyrics"]
    )
}

@available(iOS 27.0, *)
extension SiriActionRegistry {
    static let workflowIntents: [any SiriCataloguedIntent.Type] = [
    GenerateSavePlayListenifyPlaylistWorkflowIntent.self,
    GenerateDownloadListenifyPlaylistWorkflowIntent.self,
    AddSongToPlaylistAndPlayNextWorkflowIntent.self,
    StartListenifyPlaylistDJWorkflowIntent.self,
    CreateListenifyStatisticsPlaylistWorkflowIntent.self,
    MergeDeduplicateListenifyPlaylistsWorkflowIntent.self,
    PrepareListenifyOfflineMusicWorkflowIntent.self,
    ApplyListenifyAudioAndPlayWorkflowIntent.self,
    CreateListenifyRediscoveryPlaylistWorkflowIntent.self,
    CreateListenifyDurationPlaylistWorkflowIntent.self,
    PrepareListenifyFavoritesOfflineWithLyricsWorkflowIntent.self,
    ]
}

