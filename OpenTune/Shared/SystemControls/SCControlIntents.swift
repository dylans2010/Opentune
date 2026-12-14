import AppIntents
import Foundation

enum SCNavigationTarget: String, AppEnum, CaseIterable, Sendable {
    case nowPlaying
    case lyrics
    case search
    case library
    case downloads
    case queue
    case listeningStatistics
    case dj

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Screen"
    static let caseDisplayRepresentations: [SCNavigationTarget: DisplayRepresentation] = [
        .nowPlaying: "Now Playing",
        .lyrics: "Lyrics",
        .search: "Search",
        .library: "Library",
        .downloads: "Downloads",
        .queue: "Queue",
        .listeningStatistics: "Listening Statistics",
        .dj: "DJ",
    ]

    var title: String {
        switch self {
        case .nowPlaying: return scLocalized("Now Playing")
        case .lyrics: return scLocalized("Lyrics")
        case .search: return scLocalized("Search")
        case .library: return scLocalized("Library")
        case .downloads: return scLocalized("Downloads")
        case .queue: return scLocalized("Queue")
        case .listeningStatistics: return scLocalized("Listening Statistics")
        case .dj: return scLocalized("DJ")
        }
    }

    var action: SCControlAction {
        switch self {
        case .nowPlaying: return .openNowPlaying
        case .lyrics: return .openLyrics
        case .search: return .openSearch
        case .library: return .openLibrary
        case .downloads: return .openDownloads
        case .queue: return .openQueue
        case .listeningStatistics: return .openListeningStatistics
        case .dj: return .openDJ
        }
    }

    var systemImage: String { action.systemImage }
}

@available(iOS 27.0, *)
struct SCSystemControlIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Run Listenify Control"
    static let description = IntentDescription("Runs a playback, library, DJ, audio or listening action through Listenify's real subsystems.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Action", default: .playPause)
    var action: SCControlAction

    init() {
        action = .playPause
    }

    init(action: SCControlAction) {
        self.action = action
    }

    func perform() async throws -> some IntentResult {
        guard !action.isNavigation else { throw SCControlError.invalidConfiguration }
        try await SCActionRouter.shared.perform(SCControlRequest(action: action))
        return .result()
    }
}

@available(iOS 27.0, *)
struct SCNavigationControlIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Listenify Screen"
    static let description = IntentDescription("Opens Listenify directly at the selected screen.")
    static let supportedModes: IntentModes = .foreground
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static var openAppWhenRun: Bool { true }
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Target", default: .nowPlaying)
    var target: SCNavigationTarget

    init() {
        target = .nowPlaying
    }

    init(target: SCNavigationTarget) {
        self.target = target
    }

    func perform() async throws -> some IntentResult {
        try await SCActionRouter.shared.perform(SCControlRequest(action: target.action))
        return .result()
    }
}

@available(iOS 27.0, *)
struct SCSetControlValueIntent: SetValueIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Set Listenify Control"
    static let description = IntentDescription("Sets a real Listenify playback or listening feature on or off.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Enabled")
    var value: Bool

    @Parameter(title: "Toggle", default: .shuffle)
    var action: SCToggleAction

    init() {
        value = false
        action = .shuffle
    }

    init(action: SCToggleAction) {
        value = false
        self.action = action
    }

    func perform() async throws -> some IntentResult {
        try await SCActionRouter.shared.setValue(action, value: value)
        return .result()
    }
}

extension SCPlaylistOperation {
    var controlAction: SCControlAction {
        switch self {
        case .play: return .playSelectedPlaylist
        case .shuffle: return .shuffleSelectedPlaylist
        case .addCurrentSong: return .addCurrentSongToPlaylist
        }
    }
}

@available(iOS 27.0, *)
struct SCPlaylistControlIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Run Playlist Control"
    static let description = IntentDescription("Plays, shuffles or updates a selected Listenify playlist.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Playlist")
    var playlist: SCPlaylistEntity?

    @Parameter(title: "Operation", default: .play)
    var operation: SCPlaylistOperation

    init() {
        playlist = nil
        operation = .play
    }

    init(playlist: SCPlaylistEntity?, operation: SCPlaylistOperation) {
        self.playlist = playlist
        self.operation = operation
    }

    func perform() async throws -> some IntentResult {
        guard let playlist else { throw SCControlError.invalidConfiguration }
        try await SCActionRouter.shared.perform(SCControlRequest(action: operation.controlAction, targetID: playlist.id, operation: operation))
        return .result()
    }

}

@available(iOS 27.0, *)
struct SCArtistControlIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Artist"
    static let description = IntentDescription("Plays the selected artist through Listenify.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Artist")
    var artist: SCArtistEntity?

    init() { artist = nil }
    init(artist: SCArtistEntity?) { self.artist = artist }

    func perform() async throws -> some IntentResult {
        guard let artist else { throw SCControlError.invalidConfiguration }
        try await SCActionRouter.shared.perform(SCControlRequest(action: .playSelectedArtist, targetID: artist.id))
        return .result()
    }
}

@available(iOS 27.0, *)
struct SCAlbumControlIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Album"
    static let description = IntentDescription("Plays the selected album through Listenify.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Album")
    var album: SCAlbumEntity?

    init() { album = nil }
    init(album: SCAlbumEntity?) { self.album = album }

    func perform() async throws -> some IntentResult {
        guard let album else { throw SCControlError.invalidConfiguration }
        try await SCActionRouter.shared.perform(SCControlRequest(action: .playSelectedAlbum, targetID: album.id))
        return .result()
    }
}

@available(iOS 27.0, *)
struct SCDJModeControlIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Start DJ Mode"
    static let description = IntentDescription("Starts Listenify DJ in the selected mode.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Mode", default: .forYou)
    var mode: SCDJMode

    init() { mode = .forYou }
    init(mode: SCDJMode) { self.mode = mode }

    func perform() async throws -> some IntentResult {
        try await SCActionRouter.shared.perform(SCControlRequest(action: .startDJ, djMode: mode))
        return .result()
    }
}

@available(iOS 27.0, *)
struct SCRadioStationControlIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Internet Radio"
    static let description = IntentDescription("Starts the selected Internet Radio station in Listenify.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Station")
    var station: SCRadioStationEntity?

    init() { station = nil }
    init(station: SCRadioStationEntity?) { self.station = station }

    func perform() async throws -> some IntentResult {
        guard let station else { throw SCControlError.invalidConfiguration }
        try await SCActionRouter.shared.perform(SCControlRequest(
            action: .startSelectedRadioStation,
            targetID: station.id,
            streamURLString: station.streamURLString.isEmpty ? nil : station.streamURLString
        ))
        return .result()
    }
}

@available(iOS 27.0, *)
struct SCSleepTimerControlIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Start Sleep Timer"
    static let description = IntentDescription("Starts a Listenify sleep timer for the selected duration.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Duration", default: .thirtyMinutes)
    var duration: SCSleepDuration

    init() { duration = .thirtyMinutes }
    init(duration: SCSleepDuration) { self.duration = duration }

    func perform() async throws -> some IntentResult {
        try await SCActionRouter.shared.perform(SCControlRequest(action: .startSleepTimer, sleepDuration: duration))
        return .result()
    }
}

@available(iOS 27.0, *)
struct SCAudioEffectControlIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Toggle Audio Effect"
    static let description = IntentDescription("Toggles the selected real Listenify audio setting.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Effect", default: .equalizer)
    var effect: SCAudioEffect

    init() { effect = .equalizer }
    init(effect: SCAudioEffect) { self.effect = effect }

    func perform() async throws -> some IntentResult {
        try await SCActionRouter.shared.perform(SCControlRequest(action: .toggleSelectedAudioEffect, audioEffect: effect))
        return .result()
    }
}

@available(iOS 27.0, *)
struct SCPlaybackModeControlIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Set Playback Mode"
    static let description = IntentDescription("Applies the selected Listenify playback mode.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Mode", default: .shuffle)
    var mode: SCPlaybackMode

    init() { mode = .shuffle }
    init(mode: SCPlaybackMode) { self.mode = mode }

    func perform() async throws -> some IntentResult {
        try await SCActionRouter.shared.perform(SCControlRequest(action: mode.action))
        return .result()
    }
}

@available(iOS 27.0, *)
struct SCControlConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Listenify Action"
    static let description = IntentDescription("Choose which real Listenify action this control runs.")

    @Parameter(title: "Action", default: .playPause)
    var action: SCControlAction

    init() { action = .playPause }
}

@available(iOS 27.0, *)
struct SCNavigationConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Listenify Screen"

    @Parameter(title: "Screen", default: .nowPlaying)
    var target: SCNavigationTarget

    init() { target = .nowPlaying }
}

@available(iOS 27.0, *)
struct SCPlaylistConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Playlist Control"

    @Parameter(title: "Playlist")
    var playlist: SCPlaylistEntity?

    @Parameter(title: "Operation", default: .play)
    var operation: SCPlaylistOperation

    init() {
        playlist = nil
        operation = .play
    }
}

@available(iOS 27.0, *)
struct SCArtistConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Artist"

    @Parameter(title: "Artist")
    var artist: SCArtistEntity?

    init() { artist = nil }
}

@available(iOS 27.0, *)
struct SCAlbumConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Album"

    @Parameter(title: "Album")
    var album: SCAlbumEntity?

    init() { album = nil }
}

@available(iOS 27.0, *)
struct SCDJModeConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose DJ Mode"

    @Parameter(title: "Mode", default: .forYou)
    var mode: SCDJMode

    init() { mode = .forYou }
}

@available(iOS 27.0, *)
struct SCRadioStationConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Radio Station"

    @Parameter(title: "Station")
    var station: SCRadioStationEntity?

    init() { station = nil }
}

@available(iOS 27.0, *)
struct SCSleepTimerConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Sleep Duration"

    @Parameter(title: "Duration", default: .thirtyMinutes)
    var duration: SCSleepDuration

    init() { duration = .thirtyMinutes }
}

@available(iOS 27.0, *)
struct SCAudioEffectConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Audio Effect"

    @Parameter(title: "Effect", default: .equalizer)
    var effect: SCAudioEffect

    init() { effect = .equalizer }
}

@available(iOS 27.0, *)
struct SCPlaybackModeConfigurationIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Playback Mode"

    @Parameter(title: "Mode", default: .shuffle)
    var mode: SCPlaybackMode

    init() { mode = .shuffle }
}
