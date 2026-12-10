import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.0, *)
struct ShareListenifySongIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Get Share Link for Song in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Returns a public link for a song so it can be passed to a share or message action. Uses the song playing now when no song is given. Nothing is sent by this action itself; imported files have no link.",
        categoryName: "Social"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Song", description: "The song to share. The current song is used when empty.")
    var song: ListenifySong?

    static var parameterSummary: some ParameterSummary {
        Summary("Get a share link for \(\.$song) from Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<URL> {
        .result(value: try await siri.run(Self.catalog.id) { manager in
            try manager.shareURL(for: try song.map(manager.song(for:)) ?? manager.currentSong())
        })
    }

    static let catalog = SiriActionDescriptor(
        ShareListenifySongIntent.self, .social, "square.and.arrow.up",
        examples: ["Share this song from Listenify", "Get a link to Blinding Lights from Listenify"],
        parameters: [.optional("Song", "Defaults to the song playing now.")],
        content: ["Songs"],
        keywords: ["share", "link", "send"]
    )
}

@available(iOS 27.0, *)
struct ShareListenifyAlbumIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Get Shareable Text for Album in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Returns an album's title, artist and track list from the Listenify library as text, ready to pass to a share or message action. Nothing is sent by this action itself.",
        categoryName: "Social"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Album")
    var album: ListenifyAlbum

    static var parameterSummary: some ParameterSummary {
        Summary("Get shareable text for \(\.$album) from Listenify")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some ReturnsValue<String> {
        .result(value: try await siri.run(Self.catalog.id) { manager in
            let resolved = try manager.album(for: album)
            let tracks = resolved.songs.enumerated().map { "\($0.offset + 1). \($0.element.title)" }
            return (["\(resolved.title) — \(resolved.artist)", ""] + tracks).joined(separator: "\n")
        })
    }

    static let catalog = SiriActionDescriptor(
        ShareListenifyAlbumIntent.self, .social, "square.and.arrow.up.on.square",
        examples: ["Share the album After Hours from Listenify"],
        parameters: [.required("Album", "An album in your library.")],
        content: ["Albums"],
        keywords: ["share", "album"]
    )
}

@available(iOS 27.0, *)
struct SetListenifyPrivateListeningIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Turn Listenify Private Listening On or Off"
    static let description: IntentDescription? = IntentDescription(
        "Turns private listening on or off for the signed-in Listenify account. While it is on, friends can't see what the person is listening to.",
        categoryName: "Social"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Private Listening")
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Turn Listenify private listening \(\.$enabled)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { try $0.setPrivateListening(enabled) }
        return .result(dialog: enabled ? "Private listening is on. Friends can't see what you play." : "Private listening is off. Friends can see what you play.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyPrivateListeningIntent.self, .social, "eye.slash",
        examples: ["Turn on private listening in Listenify", "Stop sharing what I'm listening to in Listenify"],
        parameters: [.required("Private Listening", "On or off.")],
        features: [.social, .presence],
        account: true,
        keywords: ["private", "incognito", "listening status", "activity"]
    )
}

@available(iOS 27.0, *)
struct SetListenifyListeningHistoryIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Turn Listenify Listening History On or Off"
    static let description: IntentDescription? = IntentDescription(
        "Turns recording of listening history on or off in Listenify. While it is off, plays are not added to history, statistics or recommendations.",
        categoryName: "Settings"
    )
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Record History")
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Turn Listenify listening history \(\.$enabled)")
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await siri.run(Self.catalog.id) { $0.setListeningHistory(enabled) }
        return .result(dialog: enabled ? "Listenify is recording your listening history." : "Listenify has stopped recording listening history.")
    }

    static let catalog = SiriActionDescriptor(
        SetListenifyListeningHistoryIntent.self, .settings, "clock.badge.xmark",
        examples: ["Stop recording my listening history in Listenify", "Turn listening history back on in Listenify"],
        parameters: [.required("Record History", "On or off.")],
        keywords: ["history", "privacy", "record"]
    )
}

@available(iOS 27.0, *)
extension SiriActionRegistry {
    static let socialIntents: [any SiriCataloguedIntent.Type] = [
        ShareListenifySongIntent.self, ShareListenifyAlbumIntent.self, ShareListenifyPlaylistIntent.self,
        SetListenifyPrivateListeningIntent.self,
    ]
}
