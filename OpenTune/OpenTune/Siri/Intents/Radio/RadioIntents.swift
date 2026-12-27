import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@AppIntent(.tool)
struct PlayListenifyRadioStationIntent: SiriCataloguedIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Listenify Internet Radio"
    static let description: IntentDescription? = IntentDescription(
        "Plays live internet radio in Listenify: a specific saved or recently played station, or the best matching station for a genre and, optionally, a country. Live radio replaces music playback. Needs an internet connection.",
        categoryName: "Radio",
        searchKeywords: ["radio station", "live radio", "jazz radio", "news radio", "radio from", "favorite station"]
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Station", description: "A saved or recently played radio station. Leave empty to choose by genre or country.")
    var station: ListenifyRadioStation?

    @Parameter(title: "Genre", description: "A radio genre or tag such as jazz, news or classical. Used when no station is given.")
    var genre: String?

    @Parameter(title: "Country", description: "Country name such as France or Japan. Used when no station is given.")
    var country: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$station) radio in Listenify") {
            \.$genre
            \.$country
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> & ProvidesDialog {
        let name = try await siri.run(Self.catalog.id, exclusive: true) { manager in
            if let station { return try await manager.playRadioStation(id: station.id) }
            guard genre?.isEmpty == false || country?.isEmpty == false else {
                let favorites = RadioPlaybackManager.shared
                if !favorites.favoritesLoaded { await favorites.refreshUserData() }
                guard let favorite = favorites.favorites.first else {
                    throw SiriError.nothingMatched(String(localized: "a saved station. Name a station, genre or country"))
                }
                return try await manager.play(favorite)
            }
            return try await manager.playRadio(tag: genre, country: country)
        }
        return .result(value: name, dialog: "Playing \(name) radio.")
    }

    static let catalog = SiriActionDescriptor(
        PlayListenifyRadioStationIntent.self, .radio, "dot.radiowaves.left.and.right",
        examples: [
            "Play jazz radio in Listenify",
            "Play radio from France in Listenify",
            "Play my favorite radio station in Listenify",
        ],
        parameters: [
            .optional("Station", "A saved or recently played station."),
            .optional("Genre", "A genre or tag such as jazz."),
            .optional("Country", "A country name."),
        ],
        content: ["Radio stations"], features: [.radio],
        keywords: ["radio", "station", "genre", "country", "live", "favorite station"]
    )
}

@available(iOS 27.3, *)
struct FindListenifyRadioStationsIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Find Internet Radio Stations in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Returns internet radio stations from Listenify's radio directory that match a name.",
        categoryName: "Radio"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Name")
    var query: String

    static var parameterSummary: some ParameterSummary {
        Summary("Find radio stations named \(\.$query) in Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<[ListenifyRadioStation]> {
        .result(value: try await siri.run(Self.catalog.id) { try await $0.findRadioStations(matching: query).map($0.entity) })
    }

    static let catalog = SiriActionDescriptor(
        FindListenifyRadioStationsIntent.self, .radio, "antenna.radiowaves.left.and.right",
        examples: ["Find BBC radio stations in Listenify"],
        parameters: [.required("Name", "All or part of a station name.")],
        content: ["Radio stations"], features: [.radio],
        keywords: ["radio", "search", "stations"]
    )
}

@available(iOS 27.3, *)
struct SetListenifyRadioFavoriteIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Save or Remove Listenify Radio Station"
    static let description: IntentDescription? = IntentDescription(
        "Adds a radio station to the person's Listenify radio favorites or removes it. Uses the station playing now when none is given.",
        categoryName: "Radio"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Station", description: "The station. The one playing now is used when empty.")
    var station: ListenifyRadioStation?

    @Parameter(title: "Favorite", default: true)
    var favorite: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$station) as a Listenify radio favorite: \(\.$favorite)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = try await siri.run(Self.catalog.id) { try await $0.setRadioFavorite(favorite, stationID: station?.id) }
        return .result(dialog: favorite ? "Saved \(name) to your stations." : "Removed \(name) from your stations.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyRadioFavoriteIntent.self, .radio, "star",
        examples: ["Save this radio station in Listenify", "Remove this station from my Listenify favorites"],
        parameters: [.optional("Station", "Defaults to the station playing now."), .optional("Favorite", "On to save, off to remove.")],
        content: ["Radio stations"], features: [.radio],
        keywords: ["radio", "favorite", "save station"]
    )
}

@available(iOS 27.3, *)
struct StopListenifyRadioIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Stop Listenify Radio"
    static let description: IntentDescription? = IntentDescription("Stops the internet radio station playing in Listenify.", categoryName: "Radio")
    static let supportedModes: IntentModes = .background

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = try await siri.run(Self.catalog.id) { try $0.stopRadio() }
        return .result(dialog: "Stopped \(name).")
    }

    static let catalog = SiriActionDescriptor(
        StopListenifyRadioIntent.self, .radio, "stop.circle",
        examples: ["Stop the radio in Listenify"],
        features: [.radio],
        keywords: ["radio", "stop"]
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let radioIntents: [any SiriCataloguedIntent.Type] = [
        PlayListenifyRadioStationIntent.self, FindListenifyRadioStationsIntent.self, SetListenifyRadioFavoriteIntent.self,
        StopListenifyRadioIntent.self,
    ]
}
