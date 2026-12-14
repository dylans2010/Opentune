import AppIntents
import Foundation

func scLocalized(_ keyAndValue: String.LocalizationValue) -> String {
    String(localized: keyAndValue)
}

enum SCControlAction: String, AppEnum, CaseIterable, Sendable {
    case playPause
    case resumePlayback
    case nextSong
    case previousSong
    case restartCurrentSong
    case shuffle
    case repeatAll
    case repeatOne
    case intelligentShuffle
    case playFavorites
    case playDownloadedMusic
    case playRecentlyPlayedMusic
    case playMostPlayedMusic
    case rediscoverMusic
    case surpriseMe
    case startDJ
    case stopDJ
    case toggleDJ
    case refreshDJQueue
    case discoverNewMusic
    case playSimilarMusic
    case startPersonalizedRadio
    case favoriteCurrentSong
    case unfavoriteCurrentSong
    case toggleCleanMusic
    case toggleSingMode
    case toggleTransitionStudio
    case cancelSleepTimer
    case playSelectedPlaylist
    case shuffleSelectedPlaylist
    case addCurrentSongToPlaylist
    case playSelectedArtist
    case playSelectedAlbum
    case startSelectedRadioStation
    case startSleepTimer
    case toggleSelectedAudioEffect
    case openNowPlaying
    case openLyrics
    case openSearch
    case openLibrary
    case openDownloads
    case openQueue
    case openListeningStatistics
    case openDJ

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Control Action"

    static let caseDisplayRepresentations: [SCControlAction: DisplayRepresentation] = [
        .playPause: DisplayRepresentation(title: "Play / Pause", synonyms: ["Pause", "Play"]),
        .resumePlayback: DisplayRepresentation(title: "Resume Playback", synonyms: ["Resume"]),
        .nextSong: DisplayRepresentation(title: "Next Song", synonyms: ["Skip"]),
        .previousSong: DisplayRepresentation(title: "Previous Song", synonyms: ["Back"]),
        .restartCurrentSong: "Restart Current Song",
        .shuffle: DisplayRepresentation(title: "Shuffle", synonyms: ["Toggle Shuffle"]),
        .repeatAll: DisplayRepresentation(title: "Repeat All", synonyms: ["Repeat"]),
        .repeatOne: DisplayRepresentation(title: "Repeat One", synonyms: ["Repeat Song"]),
        .intelligentShuffle: DisplayRepresentation(title: "Intelligent Shuffle", synonyms: ["Smart Shuffle"]),
        .playFavorites: DisplayRepresentation(title: "Play Favorites", synonyms: ["Play Liked Songs"]),
        .playDownloadedMusic: "Play Downloaded Music",
        .playRecentlyPlayedMusic: "Play Recently Played",
        .playMostPlayedMusic: "Play Most Played",
        .rediscoverMusic: DisplayRepresentation(title: "Rediscover", synonyms: ["Play forgotten favorites"]),
        .surpriseMe: "Surprise Me",
        .startDJ: "Start DJ",
        .stopDJ: "Stop DJ",
        .toggleDJ: "Toggle DJ",
        .refreshDJQueue: "Refresh DJ Queue",
        .discoverNewMusic: "Discover New Music",
        .playSimilarMusic: "Play Similar Music",
        .startPersonalizedRadio: "Start Personalized Radio",
        .favoriteCurrentSong: "Favorite Current Song",
        .unfavoriteCurrentSong: "Unfavorite Current Song",
        .toggleCleanMusic: "Toggle Clean Music",
        .toggleSingMode: "Toggle Sing",
        .toggleTransitionStudio: "Toggle AutoMix",
        .cancelSleepTimer: "Cancel Sleep Timer",
        .playSelectedPlaylist: "Play Playlist",
        .shuffleSelectedPlaylist: "Shuffle Playlist",
        .addCurrentSongToPlaylist: "Add Current Song to Playlist",
        .playSelectedArtist: "Play Artist",
        .playSelectedAlbum: "Play Album",
        .startSelectedRadioStation: "Play Radio Station",
        .startSleepTimer: "Start Sleep Timer",
        .toggleSelectedAudioEffect: "Toggle Audio Effect",
        .openNowPlaying: "Open Now Playing",
        .openLyrics: "Open Lyrics",
        .openSearch: "Open Search",
        .openLibrary: "Open Library",
        .openDownloads: "Open Downloads",
        .openQueue: "Open Queue",
        .openListeningStatistics: "Open Listening Statistics",
        .openDJ: "Open DJ",
    ]

    var displayTitle: String {
        switch self {
        case .playPause: return scLocalized("Play / Pause")
        case .resumePlayback: return scLocalized("Resume Playback")
        case .nextSong: return scLocalized("Next Song")
        case .previousSong: return scLocalized("Previous Song")
        case .restartCurrentSong: return scLocalized("Restart Current Song")
        case .shuffle: return scLocalized("Shuffle")
        case .repeatAll: return scLocalized("Repeat All")
        case .repeatOne: return scLocalized("Repeat One")
        case .intelligentShuffle: return scLocalized("Intelligent Shuffle")
        case .playFavorites: return scLocalized("Play Favorites")
        case .playDownloadedMusic: return scLocalized("Play Downloads")
        case .playRecentlyPlayedMusic: return scLocalized("Play Recently Played")
        case .playMostPlayedMusic: return scLocalized("Play Most Played")
        case .rediscoverMusic: return scLocalized("Rediscover")
        case .surpriseMe: return scLocalized("Surprise Me")
        case .startDJ: return scLocalized("Start DJ")
        case .stopDJ: return scLocalized("Stop DJ")
        case .toggleDJ: return scLocalized("Toggle DJ")
        case .refreshDJQueue: return scLocalized("Refresh DJ Queue")
        case .discoverNewMusic: return scLocalized("Discover New Music")
        case .playSimilarMusic: return scLocalized("Play Similar Music")
        case .startPersonalizedRadio: return scLocalized("Start Personalized Radio")
        case .favoriteCurrentSong: return scLocalized("Favorite Current Song")
        case .unfavoriteCurrentSong: return scLocalized("Unfavorite Current Song")
        case .toggleCleanMusic: return scLocalized("Toggle Clean Music")
        case .toggleSingMode: return scLocalized("Toggle Sing")
        case .toggleTransitionStudio: return scLocalized("Toggle AutoMix")
        case .cancelSleepTimer: return scLocalized("Cancel Sleep Timer")
        case .playSelectedPlaylist: return scLocalized("Play Playlist")
        case .shuffleSelectedPlaylist: return scLocalized("Shuffle Playlist")
        case .addCurrentSongToPlaylist: return scLocalized("Add Current Song to Playlist")
        case .playSelectedArtist: return scLocalized("Play Artist")
        case .playSelectedAlbum: return scLocalized("Play Album")
        case .startSelectedRadioStation: return scLocalized("Play Radio Station")
        case .startSleepTimer: return scLocalized("Start Sleep Timer")
        case .toggleSelectedAudioEffect: return scLocalized("Toggle Audio Effect")
        case .openNowPlaying: return scLocalized("Open Now Playing")
        case .openLyrics: return scLocalized("Open Lyrics")
        case .openSearch: return scLocalized("Open Search")
        case .openLibrary: return scLocalized("Open Library")
        case .openDownloads: return scLocalized("Open Downloads")
        case .openQueue: return scLocalized("Open Queue")
        case .openListeningStatistics: return scLocalized("Open Listening Statistics")
        case .openDJ: return scLocalized("Open DJ")
        }
    }

    var systemImage: String {
        switch self {
        case .playPause: return "playpause.fill"
        case .resumePlayback: return "play.fill"
        case .nextSong: return "forward.end.fill"
        case .previousSong: return "backward.end.fill"
        case .restartCurrentSong: return "arrow.counterclockwise"
        case .shuffle: return "shuffle"
        case .repeatAll: return "repeat"
        case .repeatOne: return "repeat.1"
        case .intelligentShuffle: return "wand.and.stars"
        case .playFavorites: return "heart.fill"
        case .playDownloadedMusic: return "arrow.down.circle.fill"
        case .playRecentlyPlayedMusic: return "clock.arrow.circlepath"
        case .playMostPlayedMusic: return "chart.bar.fill"
        case .rediscoverMusic: return "sparkles.rectangle.stack"
        case .surpriseMe: return "dice.fill"
        case .startDJ, .toggleDJ: return "dot.radiowaves.left.and.right"
        case .stopDJ: return "stop.circle"
        case .refreshDJQueue: return "arrow.triangle.2.circlepath"
        case .discoverNewMusic: return "sparkle.magnifyingglass"
        case .playSimilarMusic: return "waveform.path.ecg"
        case .startPersonalizedRadio: return "antenna.radiowaves.left.and.right"
        case .favoriteCurrentSong: return "heart.fill"
        case .unfavoriteCurrentSong: return "heart.slash"
        case .toggleCleanMusic: return "eye.slash"
        case .toggleSingMode: return "music.mic"
        case .toggleTransitionStudio: return "arrow.triangle.merge"
        case .cancelSleepTimer: return "moon.zzz.fill"
        case .playSelectedPlaylist: return "play.fill"
        case .shuffleSelectedPlaylist: return "shuffle"
        case .addCurrentSongToPlaylist: return "plus"
        case .playSelectedArtist: return "music.microphone"
        case .playSelectedAlbum: return "square.stack"
        case .startSelectedRadioStation: return "dot.radiowaves.left.and.right"
        case .startSleepTimer: return "moon.zzz.fill"
        case .toggleSelectedAudioEffect: return "slider.vertical.3"
        case .openNowPlaying: return "play.rectangle"
        case .openLyrics: return "quote.bubble"
        case .openSearch: return "magnifyingglass"
        case .openLibrary: return "music.note.list"
        case .openDownloads: return "arrow.down.circle"
        case .openQueue: return "list.bullet"
        case .openListeningStatistics: return "chart.xyaxis.line"
        case .openDJ: return "dot.radiowaves.left.and.right"
        }
    }

    var isNavigation: Bool {
        switch self {
        case .openNowPlaying, .openLyrics, .openSearch, .openLibrary, .openDownloads, .openQueue, .openListeningStatistics, .openDJ:
            return true
        default:
            return false
        }
    }
}

enum SCToggleAction: String, AppEnum, CaseIterable, Sendable {
    case cleanMusic
    case singMode
    case transitionStudio
    case shuffle

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Toggle"

    static let caseDisplayRepresentations: [SCToggleAction: DisplayRepresentation] = [
        .cleanMusic: DisplayRepresentation(title: "Clean Music", synonyms: ["Clean Mode"]),
        .singMode: DisplayRepresentation(title: "Sing", synonyms: ["Sing Mode"]),
        .transitionStudio: DisplayRepresentation(title: "AutoMix", synonyms: ["Transition Studio"]),
        .shuffle: "Shuffle",
    ]

    var displayTitle: String {
        switch self {
        case .cleanMusic: return scLocalized("Clean Music")
        case .singMode: return scLocalized("Sing")
        case .transitionStudio: return scLocalized("AutoMix")
        case .shuffle: return scLocalized("Shuffle")
        }
    }

    var systemImage: String {
        switch self {
        case .cleanMusic: return "eye.slash"
        case .singMode: return "music.mic"
        case .transitionStudio: return "arrow.triangle.merge"
        case .shuffle: return "shuffle"
        }
    }
}

enum SCPlaylistOperation: String, AppEnum, CaseIterable, Sendable {
    case play
    case shuffle
    case addCurrentSong

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist Operation"
    static let caseDisplayRepresentations: [SCPlaylistOperation: DisplayRepresentation] = [
        .play: "Play",
        .shuffle: "Shuffle",
        .addCurrentSong: "Add Current Song",
    ]

    var title: String {
        switch self {
        case .play: return scLocalized("Play")
        case .shuffle: return scLocalized("Shuffle")
        case .addCurrentSong: return scLocalized("Add Current Song")
        }
    }

    var systemImage: String {
        switch self {
        case .play: return "play.fill"
        case .shuffle: return "shuffle"
        case .addCurrentSong: return "plus"
        }
    }
}

enum SCDJMode: String, AppEnum, CaseIterable, Sendable {
    case forYou
    case discover
    case favorites
    case rediscover
    case mix
    case mood
    case similar
    case energy
    case chill
    case focus
    case throwback
    case surprise

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "DJ Mode"
    static let caseDisplayRepresentations: [SCDJMode: DisplayRepresentation] = [
        .forYou: "For You",
        .discover: "Discover",
        .favorites: "Favorites",
        .rediscover: "Rediscover",
        .mix: "Mix",
        .mood: "Mood",
        .similar: "Similar",
        .energy: "Energy",
        .chill: "Chill",
        .focus: "Focus",
        .throwback: "Throwback",
        .surprise: "Surprise",
    ]

    var title: String {
        switch self {
        case .forYou: return scLocalized("For You")
        case .discover: return scLocalized("Discover")
        case .favorites: return scLocalized("Favorites")
        case .rediscover: return scLocalized("Rediscover")
        case .mix: return scLocalized("Mix")
        case .mood: return scLocalized("Mood")
        case .similar: return scLocalized("Similar")
        case .energy: return scLocalized("Energy")
        case .chill: return scLocalized("Chill")
        case .focus: return scLocalized("Focus")
        case .throwback: return scLocalized("Throwback")
        case .surprise: return scLocalized("Surprise")
        }
    }
}

enum SCSleepDuration: String, AppEnum, CaseIterable, Sendable {
    case fiveMinutes = "5"
    case tenMinutes = "10"
    case fifteenMinutes = "15"
    case thirtyMinutes = "30"
    case fortyFiveMinutes = "45"
    case sixtyMinutes = "60"
    case ninetyMinutes = "90"
    case endOfSong

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sleep Duration"
    static let caseDisplayRepresentations: [SCSleepDuration: DisplayRepresentation] = [
        .fiveMinutes: "5 Minutes",
        .tenMinutes: "10 Minutes",
        .fifteenMinutes: "15 Minutes",
        .thirtyMinutes: "30 Minutes",
        .fortyFiveMinutes: "45 Minutes",
        .sixtyMinutes: "1 Hour",
        .ninetyMinutes: "90 Minutes",
        .endOfSong: "End of Song",
    ]

    var minutes: Int? { Int(rawValue) }

    var title: String {
        switch self {
        case .fiveMinutes: return scLocalized("5 Minutes")
        case .tenMinutes: return scLocalized("10 Minutes")
        case .fifteenMinutes: return scLocalized("15 Minutes")
        case .thirtyMinutes: return scLocalized("30 Minutes")
        case .fortyFiveMinutes: return scLocalized("45 Minutes")
        case .sixtyMinutes: return scLocalized("1 Hour")
        case .ninetyMinutes: return scLocalized("90 Minutes")
        case .endOfSong: return scLocalized("End of Song")
        }
    }
}

enum SCAudioEffect: String, AppEnum, CaseIterable, Sendable {
    case equalizer
    case volumeNormalization
    case gaplessPlayback
    case monoAudio
    case spatialAudio
    case autoplay
    case keepPitch

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audio Effect"
    static let caseDisplayRepresentations: [SCAudioEffect: DisplayRepresentation] = [
        .equalizer: "Equalizer",
        .volumeNormalization: "Volume Normalization",
        .gaplessPlayback: "Gapless Playback",
        .monoAudio: "Mono Audio",
        .spatialAudio: "Spatial Audio",
        .autoplay: "Autoplay",
        .keepPitch: "Keep Pitch",
    ]

    var title: String {
        switch self {
        case .equalizer: return scLocalized("Equalizer")
        case .volumeNormalization: return scLocalized("Volume Normalization")
        case .gaplessPlayback: return scLocalized("Gapless Playback")
        case .monoAudio: return scLocalized("Mono Audio")
        case .spatialAudio: return scLocalized("Spatial Audio")
        case .autoplay: return scLocalized("Autoplay")
        case .keepPitch: return scLocalized("Keep Pitch")
        }
    }

    var systemImage: String {
        switch self {
        case .equalizer: return "slider.vertical.3"
        case .volumeNormalization: return "waveform"
        case .gaplessPlayback: return "link"
        case .monoAudio: return "circle.fill"
        case .spatialAudio: return "speaker.wave.3.fill"
        case .autoplay: return "infinity"
        case .keepPitch: return "tuningfork"
        }
    }
}

enum SCPlaybackMode: String, AppEnum, CaseIterable, Sendable {
    case shuffle
    case repeatAll
    case repeatOne
    case intelligentShuffle

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playback Mode"
    static let caseDisplayRepresentations: [SCPlaybackMode: DisplayRepresentation] = [
        .shuffle: "Shuffle",
        .repeatAll: "Repeat All",
        .repeatOne: "Repeat One",
        .intelligentShuffle: "Intelligent Shuffle",
    ]

    var title: String {
        switch self {
        case .shuffle: return scLocalized("Shuffle")
        case .repeatAll: return scLocalized("Repeat All")
        case .repeatOne: return scLocalized("Repeat One")
        case .intelligentShuffle: return scLocalized("Intelligent Shuffle")
        }
    }

    var action: SCControlAction {
        switch self {
        case .shuffle: return .shuffle
        case .repeatAll: return .repeatAll
        case .repeatOne: return .repeatOne
        case .intelligentShuffle: return .intelligentShuffle
        }
    }

    var systemImage: String { action.systemImage }
}

struct SCControlOption: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var imageName: String
    var streamURLString: String?

    init(id: String, title: String, subtitle: String = "", imageName: String = "music.note", streamURLString: String? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.imageName = imageName
        self.streamURLString = streamURLString
    }
}

struct SCControlConfigurationSnapshot: Codable, Sendable {
    var playlists: [SCControlOption]
    var artists: [SCControlOption]
    var albums: [SCControlOption]
    var radioStations: [SCControlOption]
    var toggleStates: [String: Bool]
    var updatedAt: Date

    static let empty = SCControlConfigurationSnapshot(
        playlists: [], artists: [], albums: [], radioStations: [], toggleStates: [:], updatedAt: .distantPast
    )
}

struct SCControlRequest: Sendable, Equatable {
    var action: SCControlAction
    var targetID: String?
    var operation: SCPlaylistOperation?
    var djMode: SCDJMode?
    var sleepDuration: SCSleepDuration?
    var audioEffect: SCAudioEffect?
    var streamURLString: String?

    init(
        action: SCControlAction,
        targetID: String? = nil,
        operation: SCPlaylistOperation? = nil,
        djMode: SCDJMode? = nil,
        sleepDuration: SCSleepDuration? = nil,
        audioEffect: SCAudioEffect? = nil,
        streamURLString: String? = nil
    ) {
        self.action = action
        self.targetID = targetID
        self.operation = operation
        self.djMode = djMode
        self.sleepDuration = sleepDuration
        self.audioEffect = audioEffect
        self.streamURLString = streamURLString
    }
}

struct SCControlDescriptor: Sendable, Hashable {
    var action: SCControlAction
    var title: String
    var subtitle: String
    var systemImage: String
    var category: String
}

enum SCControlRegistry {
    static let descriptors: [SCControlDescriptor] = SCControlAction.allCases.map {
        SCControlDescriptor(
            action: $0,
            title: $0.displayTitle,
            subtitle: subtitle(for: $0),
            systemImage: $0.systemImage,
            category: category(for: $0)
        )
    }

    static func descriptor(for action: SCControlAction) -> SCControlDescriptor {
        descriptors.first { $0.action == action } ?? SCControlDescriptor(
            action: action, title: action.displayTitle, subtitle: "", systemImage: action.systemImage, category: category(for: action)
        )
    }

    static func category(for action: SCControlAction) -> String {
        switch action {
        case .playPause, .resumePlayback, .nextSong, .previousSong, .restartCurrentSong, .shuffle, .repeatAll, .repeatOne,
             .intelligentShuffle, .playFavorites, .playDownloadedMusic, .playRecentlyPlayedMusic, .playMostPlayedMusic,
             .rediscoverMusic, .surpriseMe, .playSelectedPlaylist, .shuffleSelectedPlaylist, .playSelectedArtist, .playSelectedAlbum,
             .startSelectedRadioStation:
            return scLocalized("Playback")
        case .startDJ, .stopDJ, .toggleDJ, .refreshDJQueue, .discoverNewMusic, .playSimilarMusic, .startPersonalizedRadio:
            return scLocalized("DJ & Intelligence")
        case .favoriteCurrentSong, .unfavoriteCurrentSong, .addCurrentSongToPlaylist:
            return scLocalized("Library")
        case .toggleCleanMusic, .toggleSingMode, .toggleTransitionStudio, .cancelSleepTimer, .startSleepTimer, .toggleSelectedAudioEffect:
            return scLocalized("Audio & Listening")
        case .openNowPlaying, .openLyrics, .openSearch, .openLibrary, .openDownloads, .openQueue, .openListeningStatistics, .openDJ:
            return scLocalized("Navigation")
        }
    }

    static func subtitle(for action: SCControlAction) -> String {
        switch action {
        case .playPause: return scLocalized("Plays or pauses the real playback engine.")
        case .resumePlayback: return scLocalized("Resumes the current song or radio stream.")
        case .nextSong: return scLocalized("Skips to the next real queue entry.")
        case .previousSong: return scLocalized("Returns to the previous song.")
        case .restartCurrentSong: return scLocalized("Restarts the current song.")
        case .shuffle: return scLocalized("Toggles standard shuffle.")
        case .repeatAll: return scLocalized("Toggles repeat-all.")
        case .repeatOne: return scLocalized("Toggles repeat-one.")
        case .intelligentShuffle: return scLocalized("Toggles Intelligent Shuffle.")
        case .playFavorites: return scLocalized("Starts favorite songs from the library.")
        case .playDownloadedMusic: return scLocalized("Starts downloaded songs.")
        case .playRecentlyPlayedMusic: return scLocalized("Starts recently played songs.")
        case .playMostPlayedMusic: return scLocalized("Starts most played songs.")
        case .rediscoverMusic: return scLocalized("Plays songs you have not heard lately.")
        case .surpriseMe: return scLocalized("Starts the DJ in Surprise mode.")
        case .startDJ: return scLocalized("Starts the configured DJ session.")
        case .stopDJ: return scLocalized("Ends the current DJ session.")
        case .toggleDJ: return scLocalized("Starts or stops the DJ.")
        case .refreshDJQueue: return scLocalized("Generates the next DJ direction.")
        case .discoverNewMusic: return scLocalized("Plays discovery recommendations.")
        case .playSimilarMusic: return scLocalized("Plays songs similar to the current one.")
        case .startPersonalizedRadio: return scLocalized("Creates a station from the current song.")
        case .favoriteCurrentSong: return scLocalized("Marks the current song as a favorite.")
        case .unfavoriteCurrentSong: return scLocalized("Removes the current song from favorites.")
        case .toggleCleanMusic: return scLocalized("Toggles the real Clean Music engine.")
        case .toggleSingMode: return scLocalized("Activates or exits Sing for the current song.")
        case .toggleTransitionStudio: return scLocalized("Toggles AutoMix transitions.")
        case .cancelSleepTimer: return scLocalized("Cancels any active sleep timer.")
        case .playSelectedPlaylist: return scLocalized("Plays the configured playlist.")
        case .shuffleSelectedPlaylist: return scLocalized("Shuffles the configured playlist.")
        case .addCurrentSongToPlaylist: return scLocalized("Adds the current song to the configured playlist.")
        case .playSelectedArtist: return scLocalized("Plays the configured artist.")
        case .playSelectedAlbum: return scLocalized("Plays the configured album.")
        case .startSelectedRadioStation: return scLocalized("Starts the configured Internet Radio station.")
        case .startSleepTimer: return scLocalized("Starts the configured sleep timer.")
        case .toggleSelectedAudioEffect: return scLocalized("Toggles the configured audio effect.")
        case .openNowPlaying: return scLocalized("Opens Now Playing.")
        case .openLyrics: return scLocalized("Opens synchronized lyrics.")
        case .openSearch: return scLocalized("Opens Search.")
        case .openLibrary: return scLocalized("Opens Library.")
        case .openDownloads: return scLocalized("Opens Downloads.")
        case .openQueue: return scLocalized("Opens the playback queue.")
        case .openListeningStatistics: return scLocalized("Opens listening statistics.")
        case .openDJ: return scLocalized("Opens the DJ screen.")
        }
    }
}

struct SCPlaylistEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Playlist"
    static let defaultQuery = SCPlaylistQuery()

    let id: String
    @Property(title: "Name") var title: String
    @Property(title: "Details") var subtitle: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)", image: .init(systemName: "music.note.list"))
    }

    init(id: String, title: String, subtitle: String = "") {
        self.id = id
        self.title = title
        self.subtitle = subtitle
    }

    init(_ option: SCControlOption) {
        self.init(id: option.id, title: option.title, subtitle: option.subtitle)
    }
}

struct SCArtistEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Artist"
    static let defaultQuery = SCArtistQuery()

    let id: String
    @Property(title: "Name") var title: String
    @Property(title: "Details") var subtitle: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)", image: .init(systemName: "music.microphone"))
    }

    init(id: String, title: String, subtitle: String = "") {
        self.id = id
        self.title = title
        self.subtitle = subtitle
    }

    init(_ option: SCControlOption) {
        self.init(id: option.id, title: option.title, subtitle: option.subtitle)
    }
}

struct SCAlbumEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Album"
    static let defaultQuery = SCAlbumQuery()

    let id: String
    @Property(title: "Name") var title: String
    @Property(title: "Details") var subtitle: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)", image: .init(systemName: "square.stack"))
    }

    init(id: String, title: String, subtitle: String = "") {
        self.id = id
        self.title = title
        self.subtitle = subtitle
    }

    init(_ option: SCControlOption) {
        self.init(id: option.id, title: option.title, subtitle: option.subtitle)
    }
}

struct SCRadioStationEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Radio Station"
    static let defaultQuery = SCRadioStationQuery()

    let id: String
    var streamURLString: String
    @Property(title: "Name") var title: String
    @Property(title: "Details") var subtitle: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)", image: .init(systemName: "dot.radiowaves.left.and.right"))
    }

    init(id: String, title: String, subtitle: String = "", streamURLString: String = "") {
        self.id = id
        self.streamURLString = streamURLString
        self.title = title
        self.subtitle = subtitle
    }

    init(_ option: SCControlOption) {
        self.init(id: option.id, title: option.title, subtitle: option.subtitle, streamURLString: option.streamURLString ?? "")
    }
}
