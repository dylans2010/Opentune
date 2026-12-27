import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct StartListenifyDJIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Start Listenify DJ"
    static let description: IntentDescription? = IntentDescription(
        "Starts a Listenify DJ session, a continuous personal stream of music, or switches a running session to another mode. Modes: For You (personal), Discover (new music), Favorites, Rediscover (forgotten favorites), Mix, Mood, Similar (close to the current song), Energy, Chill, Focus, Throwback and Surprise. To describe the music in free words instead, give the DJ an instruction.",
        categoryName: "DJ",
        searchKeywords: ["DJ", "start the DJ", "discovery session", "focus session", "throwback", "surprise me", "energy"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Mode", description: "The kind of session. Uses the person's last mode when empty.")
    var mode: ListenifyDJMode?

    static var parameterSummary: some ParameterSummary {
        Summary("Start the Listenify DJ in \(\.$mode) mode")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let direction = try await siri.run(Self.catalog.id, exclusive: true) { try await $0.startDJ(mode: mode, instruction: nil) }
        return .result(value: direction, dialog: "The DJ is playing \(direction).")
    }

    static let catalog = SiriActionDescriptor(
        StartListenifyDJIntent.self, .dj, "sparkles",
        examples: [
            "Start a DJ session in Listenify",
            "Start a discovery DJ session in Listenify",
            "Start a focus session with Listenify's DJ",
            "Tell Listenify's DJ to surprise me",
        ],
        parameters: [.optional("Mode", "For You, Discover, Favorites, Rediscover, Mix, Mood, Similar, Energy, Chill, Focus, Throwback or Surprise.")],
        content: ["Personal recommendations"], features: [.dj],
        keywords: ["dj", "session", "discover", "favorites", "rediscover", "focus", "energy", "throwback", "surprise"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct InstructListenifyDJIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Give Listenify DJ an Instruction"
    static let description: IntentDescription? = IntentDescription(
        "Tells the Listenify DJ what to play in the person's own words and starts or redirects the session accordingly, for example energetic music, something mellow for a rainy evening, or music based on my favorite artists.",
        categoryName: "DJ",
        searchKeywords: ["tell the DJ", "ask the DJ", "DJ play", "custom session"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Instruction", description: "What the DJ should play, as the person said it. For example: energetic music, or songs based on my favorite artists.")
    var instruction: String

    static var parameterSummary: some ParameterSummary {
        Summary("Tell the Listenify DJ to play \(\.$instruction)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let direction = try await siri.run(Self.catalog.id, exclusive: true) { try await $0.startDJ(mode: nil, instruction: instruction) }
        return .result(value: direction, dialog: "The DJ is playing \(direction).")
    }

    static let catalog = SiriActionDescriptor(
        InstructListenifyDJIntent.self, .dj, "text.bubble",
        examples: [
            "Tell Listenify's DJ to play energetic music",
            "Start a DJ session based on my favorite artists in Listenify",
            "Ask the Listenify DJ for something mellow",
        ],
        parameters: [.required("Instruction", "What you want to hear, in your own words.")],
        content: ["Personal recommendations"], features: [.dj],
        keywords: ["dj", "instruction", "custom", "mood", "energy"]
    )
}

@available(iOS 27.3, *)
struct StartListenifyDJFromPlaylistIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Start Listenify DJ from Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Starts a Listenify DJ session that begins with a playlist's opening song and continues with music in the same vein.",
        categoryName: "DJ"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Playlist")
    var playlist: ListenifyPlaylist

    static var parameterSummary: some ParameterSummary {
        Summary("Start the Listenify DJ from \(\.$playlist)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let direction = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            let resolved = try manager.playlist(for: playlist)
            guard !resolved.songs.isEmpty else { throw SiriError.emptyPlaylist }
            return try await manager.startDJ(mode: .similar, instruction: nil, seed: resolved.songs)
        }
        return .result(value: direction, dialog: "The DJ is continuing from \(playlist.title).")
    }

    static let catalog = SiriActionDescriptor(
        StartListenifyDJFromPlaylistIntent.self, .dj, "music.note.list",
        examples: ["Start a DJ session from my Late Night playlist in Listenify"],
        parameters: [.required("Playlist", "One of your playlists.")],
        content: ["Playlists"], features: [.dj, .playlists],
        keywords: ["dj", "playlist", "based on"]
    )
}

@available(iOS 27.3, *)
struct SetListenifyDJMoodIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Change Listenify DJ Mood"
    static let description: IntentDescription? = IntentDescription(
        "Changes the mood of the running Listenify DJ session. The DJ must already be on.",
        categoryName: "DJ"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Mood")
    var mood: ListenifyMood

    static var parameterSummary: some ParameterSummary {
        Summary("Change the Listenify DJ mood to \(\.$mood)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let direction = try await siri.run(Self.catalog.id) { try await $0.setDJMood(mood) }
        return .result(value: direction, dialog: "The DJ is now playing \(direction).")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyDJMoodIntent.self, .dj, "face.smiling",
        examples: ["Change the Listenify DJ mood to chill", "Make the Listenify DJ play workout music"],
        parameters: [.required("Mood", "Late Night, Focus, Workout, Relax, Energy, Chill or Discovery.")],
        features: [.dj],
        keywords: ["dj", "mood"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct SendListenifyDJFeedbackIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Steer Listenify DJ"
    static let description: IntentDescription? = IntentDescription(
        "Gives the running Listenify DJ feedback about the song playing now: ask for more like it, less like it, skip it and keep it out of this session, or stop picking its artist. The DJ must be on and a song must be playing.",
        categoryName: "DJ",
        searchKeywords: ["more like this", "less like this", "not this song", "avoid this artist", "play more songs like this one"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Feedback", description: "What to tell the DJ about the current song.")
    var feedback: ListenifyDJFeedback

    static var parameterSummary: some ParameterSummary {
        Summary("Tell the Listenify DJ \(\.$feedback)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let song = try await siri.run(Self.catalog.id) { $0.entity(try $0.djFeedback(feedback)) }
        switch feedback {
        case .moreLikeThis: return .result(dialog: "The DJ will play more like \(song.title).")
        case .lessLikeThis: return .result(dialog: "The DJ will play less like \(song.title).")
        case .notThisSong: return .result(dialog: "Skipped \(song.title) for this session.")
        case .avoidArtist: return .result(dialog: "The DJ will avoid \(song.artistName).")
        }
    }

    static let catalog = SiriActionDescriptor(
        SendListenifyDJFeedbackIntent.self, .dj, "hand.thumbsup",
        examples: [
            "Play more songs like this one in Listenify",
            "Tell the Listenify DJ less like this",
            "Tell the Listenify DJ to avoid this artist",
            "Not this song, Listenify DJ",
        ],
        parameters: [.required("Feedback", "More Like This, Less Like This, Not This Song or Avoid This Artist.")],
        content: ["The song playing now"], features: [.dj],
        keywords: ["dj", "more", "less", "avoid", "exclude", "feedback"]
    )
}

@available(iOS 27.3, *)
struct RefreshListenifyDJIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Refresh Listenify DJ Picks"
    static let description: IntentDescription? = IntentDescription(
        "Asks the running Listenify DJ for a new direction and a fresh queue. The current song keeps playing.",
        categoryName: "DJ"
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let direction = try await siri.run(Self.catalog.id, exclusive: true) { try await $0.refreshDJ() }
        return .result(value: direction, dialog: "The DJ changed it up: \(direction).")
    }

    static let catalog = SiriActionDescriptor(
        RefreshListenifyDJIntent.self, .dj, "arrow.triangle.2.circlepath",
        examples: ["Change it up, Listenify DJ", "Refresh the DJ in Listenify"],
        features: [.dj],
        keywords: ["dj", "refresh", "change it up", "new picks"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct ExplainListenifySongPickIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Explain Listenify Recommendation"
    static let description: IntentDescription? = IntentDescription(
        "Explains why Listenify's DJ or Smart Shuffle picked the song playing now, using the reason Listenify recorded when it made the pick. Fails if the song was not a recommendation.",
        categoryName: "DJ",
        searchKeywords: ["why is this playing", "why did you pick this", "why this song"]
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let text = try await siri.run(Self.catalog.id) { try await $0.explanation(for: try $0.currentSong()) }
        return .result(value: text, dialog: "\(text)")
    }

    static let catalog = SiriActionDescriptor(
        ExplainListenifySongPickIntent.self, .recommendations, "questionmark.bubble",
        examples: ["Why is Listenify playing this song?", "Why did the Listenify DJ pick this?"],
        content: ["The song playing now"], features: [.dj, .recommendations],
        keywords: ["why", "explain", "reason", "recommendation"]
    )
}

@available(iOS 27.3, *)
struct SetListenifyDJVoiceIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Turn Listenify DJ Voice On or Off"
    static let description: IntentDescription? = IntentDescription(
        "Turns the spoken DJ Voice commentary between songs on or off in Listenify.",
        categoryName: "DJ"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "DJ Voice")
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Turn Listenify DJ Voice \(\.$enabled)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.setDJVoice(enabled) }
        return .result(dialog: enabled ? "DJ Voice is on." : "DJ Voice is off.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyDJVoiceIntent.self, .dj, "waveform.and.mic",
        examples: ["Turn on DJ Voice in Listenify", "Turn off DJ Voice in Listenify"],
        parameters: [.required("DJ Voice", "On or off.")],
        features: [.dj, .djVoice],
        keywords: ["dj voice", "commentary", "talking"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct SaveListenifyDJSessionIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Save Listenify DJ Session as Playlist"
    static let description: IntentDescription? = IntentDescription(
        "Saves the songs the running Listenify DJ session has played and lined up as a new playlist. The DJ must be on.",
        categoryName: "DJ",
        searchKeywords: ["save the DJ", "keep this session"]
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyPlaylist> & ProvidesDialog {
        let playlist = try await siri.run(Self.catalog.id) { $0.entity(try $0.saveDJSession()) }
        return .result(value: playlist, dialog: "Saved the session as \(playlist.title) with \(playlist.songCount) songs.")
    }

    static let catalog = SiriActionDescriptor(
        SaveListenifyDJSessionIntent.self, .dj, "square.and.arrow.down",
        examples: ["Save this DJ session as a playlist in Listenify"],
        features: [.dj, .playlists],
        keywords: ["dj", "save", "playlist"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct EndListenifyDJIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "End Listenify DJ Session"
    static let description: IntentDescription? = IntentDescription(
        "Ends the running Listenify DJ session and returns to what was playing before it started.",
        categoryName: "DJ",
        searchKeywords: ["stop the DJ", "turn off the DJ", "end the session"]
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.endDJ() }
        return .result(dialog: "The DJ session has ended.")
    }

    static let catalog = SiriActionDescriptor(
        EndListenifyDJIntent.self, .dj, "xmark.circle",
        examples: ["End the DJ session in Listenify", "Turn off the Listenify DJ"],
        features: [.dj],
        keywords: ["dj", "end", "stop"]
    )
}

@available(iOS 27.3, *)
struct GetListenifyDJStatusIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify DJ Status"
    static let description: IntentDescription? = IntentDescription(
        "Returns whether the Listenify DJ is on, its direction and mode, how many songs it has lined up, and whether DJ Voice is on.",
        categoryName: "DJ"
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let text = try await siri.run(Self.catalog.id) { $0.djStatus }
        return .result(value: text, dialog: "\(text)")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyDJStatusIntent.self, .dj, "info.circle",
        examples: ["Is the Listenify DJ on?", "What is the Listenify DJ playing?"],
        features: [.dj],
        keywords: ["dj", "status"],
        preview: .djStatus
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let djIntents: [any SiriCataloguedIntent.Type] = [
        StartListenifyDJIntent.self, InstructListenifyDJIntent.self, StartListenifyDJFromPlaylistIntent.self,
        SetListenifyDJMoodIntent.self, SendListenifyDJFeedbackIntent.self, RefreshListenifyDJIntent.self,
        SetListenifyDJVoiceIntent.self, SaveListenifyDJSessionIntent.self, EndListenifyDJIntent.self,
        GetListenifyDJStatusIntent.self,
    ]
}
