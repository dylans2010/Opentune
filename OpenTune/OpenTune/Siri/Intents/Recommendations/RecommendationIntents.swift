import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct PlayListenifyRecommendationsIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Listenify Recommendations"
    static let description: IntentDescription? = IntentDescription(
        "Plays music Listenify recommends from the person's real listening: For You, Discovery (new songs and artists), Rediscover (forgotten favorites), music based on recent listening, library songs not heard lately, or a station matched to the time of day. Replaces the current queue.",
        categoryName: "Recommendations",
        searchKeywords: ["recommend music", "discover new music", "something new", "forgotten favorites", "music for right now", "music I haven't heard"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Kind", description: "Which kind of recommendation to play.", default: .forYou)
    var kind: ListenifyRecommendationKind

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$kind) recommendations in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let result = try await siri.run(Self.catalog.id, exclusive: true) { try await $0.playRecommendations(kind) }
        return .result(value: result.title, dialog: "Playing \(result.title) in Listenify.")
    }

    static let catalog = SiriActionDescriptor(
        PlayListenifyRecommendationsIntent.self, .recommendations, "wand.and.stars",
        examples: [
            "Recommend music for me in Listenify",
            "Discover new music in Listenify",
            "Play my forgotten favorites in Listenify",
            "Play music for right now in Listenify",
            "Play music I haven't heard recently in Listenify",
        ],
        parameters: [.optional("Kind", "For You, Discovery, Rediscover, Based on Recent Listening, Not Heard Lately or Right Now.")],
        content: ["Personal recommendations"], features: [.recommendations],
        keywords: ["recommend", "discover", "rediscover", "for you", "time of day", "new artists", "new songs"]
    )
}

@available(iOS 27.3, *)
struct GetListenifyRecommendationsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Get Listenify Recommendations"
    static let description: IntentDescription? = IntentDescription(
        "Returns songs Listenify recommends, without playing them, so they can be queued or added to a playlist.",
        categoryName: "Recommendations"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Kind", default: .forYou)
    var kind: ListenifyRecommendationKind

    @Parameter(title: "Limit", default: 20, inclusiveRange: (1, 100))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Get \(\.$limit) \(\.$kind) recommendations from Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[ListenifySong]> {
        .result(value: try await siri.run(Self.catalog.id) { $0.entities(try await $0.recommendations(kind, limit: limit)) })
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyRecommendationsIntent.self, .recommendations, "list.star",
        examples: ["What does Listenify recommend for me?"],
        parameters: [.optional("Kind", "Which recommendations."), .optional("Limit", "Up to 100 songs. Defaults to 20.")],
        content: ["Personal recommendations"], features: [.recommendations],
        keywords: ["recommend", "suggestions"]
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct PlayListenifyMoodIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Listenify Mood Station"
    static let description: IntentDescription? = IntentDescription(
        "Starts one of Listenify's mood stations, an endless personal station for a mood or activity: Late Night, Focus, Workout, Relax, Energy, Chill or Discovery.",
        categoryName: "Recommendations",
        searchKeywords: ["music for working out", "music to focus", "relaxing music", "chill music", "late night music", "music for studying"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Mood", description: "The mood or activity the music should fit.")
    var mood: ListenifyMood

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$mood) music in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let name = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            guard let station = await manager.moodStation(for: mood) else { throw SiriError.stationMissing }
            return try await manager.startMoodStation(id: station.id)
        }
        return .result(value: name, dialog: "Playing the \(name) station.")
    }

    static let catalog = SiriActionDescriptor(
        PlayListenifyMoodIntent.self, .recommendations, "dial.medium",
        examples: [
            "Play focus music in Listenify",
            "Play something for my workout in Listenify",
            "Play relaxing music in Listenify",
        ],
        parameters: [.required("Mood", "Late Night, Focus, Workout, Relax, Energy, Chill or Discovery.")],
        content: ["Mood Stations"], features: [.moodStations],
        keywords: ["mood", "activity", "station", "focus", "workout", "relax", "chill"]
    )
}

@available(iOS 27.3, *)
struct CreateListenifyMoodStationIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Create Listenify Mood Station"
    static let description: IntentDescription? = IntentDescription(
        "Creates a new personal mood station in Listenify from a description, such as rainy Sunday jazz. The station appears with the other Mood Stations.",
        categoryName: "Recommendations"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Description", description: "What the station should play, in the person's own words.")
    var prompt: String

    static var parameterSummary: some ParameterSummary {
        Summary("Create a Listenify mood station for \(\.$prompt)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyMoodStation> & ProvidesDialog {
        let station = try await siri.run(Self.catalog.id, exclusive: true) { ListenifyMoodStation(try await $0.createMoodStation(describing: prompt)) }
        return .result(value: station, dialog: "Created the \(station.title) station.")
    }

    static let catalog = SiriActionDescriptor(
        CreateListenifyMoodStationIntent.self, .recommendations, "plus.circle",
        examples: ["Create a mood station for rainy Sunday jazz in Listenify"],
        parameters: [.required("Description", "The mood or sound you want.")],
        content: ["Mood Stations"], features: [.moodStations],
        keywords: ["mood station", "create", "station"]
    )
}

@available(iOS 27.3, *)
struct PlayListenifyMixIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Listenify Mix"
    static let description: IntentDescription? = IntentDescription(
        "Plays one of the mixes Listenify generated from the person's listening: a Made For You mix, a Smart Collection, a Rediscover collection or an Offline Mix.",
        categoryName: "Recommendations"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Mix")
    var mix: ListenifyMix

    @Parameter(title: "Shuffle")
    var shuffle: ListenifyShuffleSetting?

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$mix) in Listenify") {
            \.$shuffle
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = try await siri.run(Self.catalog.id) { try $0.playMix(mix, shuffle: shuffle).title }
        return .result(dialog: "Playing \(title).")
    }

    static let catalog = SiriActionDescriptor(
        PlayListenifyMixIntent.self, .recommendations, "sparkles.rectangle.stack",
        examples: ["Play my Daily Mix in Listenify", "Play my Offline Mix in Listenify"],
        parameters: [.required("Mix", "A generated mix."), .optional("Shuffle", "Off, Shuffle or Smart Shuffle.")],
        content: ["Made For You", "Smart Collections", "Rediscover", "Offline Mixes"], features: [.recommendations],
        keywords: ["mix", "daily mix", "made for you", "offline mix", "personalized mix"]
    )
}

@available(iOS 27.3, *)
struct GetListenifySimilarSongsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Find Songs Similar to a Song in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Returns songs related to a given song, from Listenify's recommendation system and catalogue. Uses the song playing now when no song is given.",
        categoryName: "Recommendations"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Song", description: "The song to find similar music for. The current song is used when empty.")
    var song: ListenifySong?

    @Parameter(title: "Limit", default: 20, inclusiveRange: (1, 100))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Find \(\.$limit) songs similar to \(\.$song) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[ListenifySong]> {
        .result(value: try await siri.run(Self.catalog.id) { manager in
            let seed = try song.map(manager.song(for:)) ?? manager.currentSong()
            return manager.entities(try await manager.similarSongs(to: seed, limit: limit))
        })
    }

    static let catalog = SiriActionDescriptor(
        GetListenifySimilarSongsIntent.self, .search, "music.note.tv",
        examples: ["Find songs similar to Blinding Lights in Listenify"],
        parameters: [.optional("Song", "Defaults to the song playing now."), .optional("Limit", "Up to 100 songs.")],
        content: ["Songs"],
        keywords: ["similar", "like this", "related"]
    )
}

@available(iOS 27.3, *)
struct GetListenifySimilarArtistSongsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Find Music Similar to an Artist in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Returns songs by other artists that are related to a given artist in the Listenify library.",
        categoryName: "Recommendations"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Artist")
    var artist: ListenifyArtist

    @Parameter(title: "Limit", default: 20, inclusiveRange: (1, 100))
    var limit: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Find \(\.$limit) songs similar to \(\.$artist) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[ListenifySong]> {
        .result(value: try await siri.run(Self.catalog.id) { manager in
            manager.entities(try await manager.similarSongs(toArtist: try manager.artist(for: artist), limit: limit))
        })
    }

    static let catalog = SiriActionDescriptor(
        GetListenifySimilarArtistSongsIntent.self, .search, "person.2.wave.2",
        examples: ["Find music similar to The Weeknd in Listenify"],
        parameters: [.required("Artist", "An artist in your library."), .optional("Limit", "Up to 100 songs.")],
        content: ["Artists", "Songs"],
        keywords: ["similar artists", "related", "like"]
    )
}

@available(iOS 27.3, *)
struct RateListenifyRecommendationIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Rate Listenify Recommendation"
    static let description: IntentDescription? = IntentDescription(
        "Tells Listenify's recommendation system whether the song playing now was a good or a bad suggestion, so future recommendations adjust.",
        categoryName: "Recommendations"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Good Recommendation")
    var liked: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Rate the current Listenify recommendation as good: \(\.$liked)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = try await siri.run(Self.catalog.id) { manager in
            let song = try manager.currentSong()
            try await manager.recommendationFeedback(liked: liked, song: song)
            return song.title
        }
        return .result(dialog: liked ? "Noted. Listenify will recommend more like \(title)." : "Noted. Listenify will recommend less like \(title).")
    }

    static let catalog = SiriActionDescriptor(
        RateListenifyRecommendationIntent.self, .recommendations, "hand.thumbsup",
        examples: ["That was a good recommendation, Listenify", "Listenify, I don't want recommendations like this"],
        parameters: [.required("Good Recommendation", "On for a good suggestion, off for a bad one.")],
        content: ["The song playing now"], features: [.recommendations],
        keywords: ["feedback", "thumbs up", "thumbs down", "recommendation"]
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let recommendationIntents: [any SiriCataloguedIntent.Type] = [
        PlayListenifyRecommendationsIntent.self, GetListenifyRecommendationsIntent.self, PlayListenifyMoodIntent.self,
        CreateListenifyMoodStationIntent.self, PlayListenifyMixIntent.self, CreateListenifyStationIntent.self,
        GetListenifySimilarSongsIntent.self, GetListenifySimilarArtistSongsIntent.self, ExplainListenifySongPickIntent.self,
        RateListenifyRecommendationIntent.self,
    ]
}
