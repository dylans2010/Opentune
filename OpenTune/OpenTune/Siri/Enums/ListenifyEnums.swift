import AppIntents
import Foundation
import OpenTuneCore

// Raw values are persisted by saved shortcuts. Only ever append cases.

// MARK: Apple audio schema enums

@available(iOS 27.0, *)
@AppEnum(schema: .audio.playbackAttributes)
enum ListenifyPlaybackAttribute: String {
    case shuffle
    case `repeat`

    static let caseDisplayRepresentations: [ListenifyPlaybackAttribute: DisplayRepresentation] = [
        .shuffle: "Shuffle",
        .repeat: "Repeat",
    ]
}

@available(iOS 27.0, *)
@AppEnum(schema: .audio.queueInsertionLocation)
enum ListenifyQueueLocation: String {
    case next
    case tail

    static let caseDisplayRepresentations: [ListenifyQueueLocation: DisplayRepresentation] = [
        .next: "Play Next",
        .tail: "Play Last",
    ]
}

@available(iOS 27.0, *)
@AppEnum(schema: .audio.affinityState)
enum ListenifyAffinity: String {
    case like
    case dislike
    case unset

    static let caseDisplayRepresentations: [ListenifyAffinity: DisplayRepresentation] = [
        .like: "Like",
        .dislike: "Dislike",
        .unset: "Remove Rating",
    ]
}

// MARK: Playback

@available(iOS 27.0, *)
enum ListenifyShuffleSetting: String, AppEnum {
    case off, standard, smart

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Shuffle Mode"
    static let caseDisplayRepresentations: [ListenifyShuffleSetting: DisplayRepresentation] = [
        .off: DisplayRepresentation(title: "Off", subtitle: "Play the queue in order"),
        .standard: DisplayRepresentation(title: "Shuffle", subtitle: "Random order"),
        .smart: DisplayRepresentation(title: "Smart Shuffle", subtitle: "Order tuned to your taste, with recommendations mixed in"),
    ]
}

@available(iOS 27.0, *)
enum ListenifyRepeatMode: String, AppEnum {
    case off, all, one

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Repeat Mode"
    static let caseDisplayRepresentations: [ListenifyRepeatMode: DisplayRepresentation] = [
        .off: DisplayRepresentation(title: "Off", subtitle: "Stop at the end of the queue"),
        .all: DisplayRepresentation(title: "Repeat All", subtitle: "Start the queue again when it ends"),
        .one: DisplayRepresentation(title: "Repeat Song", subtitle: "Repeat the current song"),
    ]

    var mode: RepeatMode {
        switch self {
        case .off: .off
        case .all: .all
        case .one: .one
        }
    }

    init(_ mode: RepeatMode) {
        switch mode {
        case .off: self = .off
        case .all: self = .all
        case .one: self = .one
        }
    }
}

@available(iOS 27.0, *)
enum ListenifySeekMode: String, AppEnum {
    case to, forward, backward, restart

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Seek Mode"
    static let caseDisplayRepresentations: [ListenifySeekMode: DisplayRepresentation] = [
        .to: DisplayRepresentation(title: "Go To Position", subtitle: "Jump to the given number of seconds from the start"),
        .forward: DisplayRepresentation(title: "Skip Forward", subtitle: "Move ahead by the given number of seconds"),
        .backward: DisplayRepresentation(title: "Skip Backward", subtitle: "Move back by the given number of seconds"),
        .restart: DisplayRepresentation(title: "Restart Song", subtitle: "Go back to the beginning; seconds are ignored"),
    ]
}

@available(iOS 27.0, *)
enum ListenifyLibraryCollection: String, AppEnum {
    case favorites, downloads, recentlyAdded, recentlyPlayed, mostPlayed, allSongs, imported, notPlayedLately

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Library Collection"
    static let caseDisplayRepresentations: [ListenifyLibraryCollection: DisplayRepresentation] = [
        .favorites: DisplayRepresentation(title: "Liked Songs", subtitle: "Songs the person liked", synonyms: ["Favorites", "Favourites"]),
        .downloads: DisplayRepresentation(title: "Downloads", subtitle: "Songs stored on this device", synonyms: ["Downloaded Music", "Offline Music"]),
        .recentlyAdded: DisplayRepresentation(title: "Recently Added", subtitle: "Newest songs in the library"),
        .recentlyPlayed: DisplayRepresentation(title: "Recently Played", subtitle: "Songs from recent listening history"),
        .mostPlayed: DisplayRepresentation(title: "Most Played", subtitle: "Songs with the highest play counts"),
        .allSongs: DisplayRepresentation(title: "All Songs", subtitle: "Every song in the library", synonyms: ["Library", "My Music"]),
        .imported: DisplayRepresentation(title: "Imported", subtitle: "Audio files imported into Listenify"),
        .notPlayedLately: DisplayRepresentation(title: "Not Played Lately", subtitle: "Library songs not heard in the last 30 days"),
    ]

    var title: String {
        switch self {
        case .favorites: String(localized: "Liked Songs")
        case .downloads: String(localized: "Downloads")
        case .recentlyAdded: String(localized: "Recently Added")
        case .recentlyPlayed: String(localized: "Recently Played")
        case .mostPlayed: String(localized: "Most Played")
        case .allSongs: String(localized: "Your Library")
        case .imported: String(localized: "Imported")
        case .notPlayedLately: String(localized: "Not Played Lately")
        }
    }

    var icon: String {
        switch self {
        case .favorites: "heart.fill"
        case .downloads: "arrow.down.circle.fill"
        case .recentlyAdded: "plus.circle"
        case .recentlyPlayed: "clock"
        case .mostPlayed: "chart.bar.fill"
        case .allSongs: "books.vertical.fill"
        case .imported: "square.and.arrow.down"
        case .notPlayedLately: "clock.arrow.circlepath"
        }
    }
}

// MARK: Playlists

@available(iOS 27.0, *)
enum ListenifyPlaylistSource: String, AppEnum {
    case favorites, recentlyPlayed, listeningHistory, downloads, recommendations, topSongs, queue, similarToCurrent

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist Source"
    static let caseDisplayRepresentations: [ListenifyPlaylistSource: DisplayRepresentation] = [
        .favorites: DisplayRepresentation(title: "Liked Songs", subtitle: "A copy of the person's liked songs"),
        .recentlyPlayed: DisplayRepresentation(title: "Recently Played", subtitle: "The most recent songs in listening history"),
        .listeningHistory: DisplayRepresentation(title: "Listening History", subtitle: "Distinct songs from the full listening history, most recent first"),
        .downloads: DisplayRepresentation(title: "Downloads", subtitle: "Songs stored on this device"),
        .recommendations: DisplayRepresentation(title: "Recommendations", subtitle: "Songs Listenify recommends from real listening signals"),
        .topSongs: DisplayRepresentation(title: "Top Songs", subtitle: "The most-played songs of all time"),
        .queue: DisplayRepresentation(title: "Current Queue", subtitle: "The song playing now and everything up next"),
        .similarToCurrent: DisplayRepresentation(title: "Similar To Current Song", subtitle: "Songs related to what is playing now"),
    ]
}

@available(iOS 27.0, *)
enum ListenifyPlaylistSort: String, AppEnum {
    case title, artist, album, dateAdded, mostPlayed, duration, reversed, shuffled

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist Order"
    static let caseDisplayRepresentations: [ListenifyPlaylistSort: DisplayRepresentation] = [
        .title: "By Title",
        .artist: "By Artist",
        .album: "By Album",
        .dateAdded: DisplayRepresentation(title: "By Date Added", subtitle: "Newest additions to the library first"),
        .mostPlayed: "By Play Count",
        .duration: DisplayRepresentation(title: "By Duration", subtitle: "Shortest first"),
        .reversed: DisplayRepresentation(title: "Reversed", subtitle: "Flip the current order"),
        .shuffled: DisplayRepresentation(title: "Shuffled", subtitle: "Permanently rearrange the songs in random order"),
    ]
}

// MARK: Intelligence

@available(iOS 27.0, *)
enum ListenifyDJMode: String, AppEnum {
    case forYou, discover, favorites, rediscover, mix, mood, similar, energy, chill, focus, throwback, surprise

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "DJ Mode"
    static let caseDisplayRepresentations: [ListenifyDJMode: DisplayRepresentation] = [
        .forYou: DisplayRepresentation(title: "For You", subtitle: "A personal session from listening history"),
        .discover: DisplayRepresentation(title: "Discover", subtitle: "Mostly music the person hasn't heard"),
        .favorites: DisplayRepresentation(title: "Favorites", subtitle: "Liked and most-played songs"),
        .rediscover: DisplayRepresentation(title: "Rediscover", subtitle: "Songs the person used to play and hasn't lately"),
        .mix: DisplayRepresentation(title: "Mix", subtitle: "Familiar and new songs together"),
        .mood: DisplayRepresentation(title: "Mood", subtitle: "Follows the selected mood"),
        .similar: DisplayRepresentation(title: "Similar", subtitle: "Stays close to the song playing now"),
        .energy: DisplayRepresentation(title: "Energy", subtitle: "Upbeat, high-energy songs"),
        .chill: DisplayRepresentation(title: "Chill", subtitle: "Relaxed, low-energy songs"),
        .focus: DisplayRepresentation(title: "Focus", subtitle: "Steady music for concentration"),
        .throwback: DisplayRepresentation(title: "Throwback", subtitle: "Older songs and past favorites"),
        .surprise: DisplayRepresentation(title: "Surprise", subtitle: "An unexpected direction"),
    ]

    var mode: DJListeningMode { DJListeningMode(rawValue: rawValue) ?? .forYou }
}

@available(iOS 27.0, *)
enum ListenifyMood: String, AppEnum {
    case lateNight, focus, workout, relax, energy, chill, discovery

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mood"
    static let caseDisplayRepresentations: [ListenifyMood: DisplayRepresentation] = [
        .lateNight: "Late Night",
        .focus: "Focus",
        .workout: "Workout",
        .relax: "Relax",
        .energy: "Energy",
        .chill: "Chill",
        .discovery: "Discovery",
    ]

    var kind: MoodStationKind { MoodStationKind(rawValue: rawValue) ?? .chill }
}

@available(iOS 27.0, *)
enum ListenifyDJFeedback: String, AppEnum {
    case moreLikeThis, lessLikeThis, notThisSong, avoidArtist

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "DJ Feedback"
    static let caseDisplayRepresentations: [ListenifyDJFeedback: DisplayRepresentation] = [
        .moreLikeThis: DisplayRepresentation(title: "More Like This", subtitle: "Steer the session toward the current song"),
        .lessLikeThis: DisplayRepresentation(title: "Less Like This", subtitle: "Steer the session away from the current song"),
        .notThisSong: DisplayRepresentation(title: "Not This Song", subtitle: "Skip the current song and keep it out of this session"),
        .avoidArtist: DisplayRepresentation(title: "Avoid This Artist", subtitle: "Stop the DJ picking the current song's artist"),
    ]
}

@available(iOS 27.0, *)
enum ListenifyRecommendationKind: String, AppEnum {
    case forYou, discovery, rediscover, recentListening, notHeardLately, timeOfDay

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Recommendation Kind"
    static let caseDisplayRepresentations: [ListenifyRecommendationKind: DisplayRepresentation] = [
        .forYou: DisplayRepresentation(title: "For You", subtitle: "Personal recommendations from listening history"),
        .discovery: DisplayRepresentation(title: "Discovery", subtitle: "New songs and artists outside the library"),
        .rediscover: DisplayRepresentation(title: "Rediscover", subtitle: "Forgotten favorites from the person's past listening"),
        .recentListening: DisplayRepresentation(title: "Based on Recent Listening", subtitle: "Songs related to what was played most recently"),
        .notHeardLately: DisplayRepresentation(title: "Not Heard Lately", subtitle: "Library songs not played in the last 30 days"),
        .timeOfDay: DisplayRepresentation(title: "Right Now", subtitle: "A mood station matched to the current time of day"),
    ]
}

// MARK: Statistics

@available(iOS 27.0, *)
enum ListenifyPeriod: String, AppEnum {
    case today, yesterday, thisWeek, lastWeek, thisMonth, lastMonth, thisYear, lastYear, allTime

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listening Period"
    static let caseDisplayRepresentations: [ListenifyPeriod: DisplayRepresentation] = [
        .today: "Today",
        .yesterday: "Yesterday",
        .thisWeek: "This Week",
        .lastWeek: "Last Week",
        .thisMonth: "This Month",
        .lastMonth: "Last Month",
        .thisYear: "This Year",
        .lastYear: "Last Year",
        .allTime: "All Time",
    ]

    var statisticsPeriod: StatisticsPeriod {
        let today = StatisticsDay.today()
        let firstWeekday = Calendar.current.firstWeekday
        switch self {
        case .today: return .day(today)
        case .yesterday: return .day(today - 1)
        case .thisWeek: return .week(containing: today, firstWeekday: firstWeekday)
        case .lastWeek: return .week(containing: today - 7, firstWeekday: firstWeekday)
        case .thisMonth: return .month(containing: today)
        case .lastMonth:
            let civil = StatisticsDay.civil(today)
            return civil.month == 1 ? .month(year: civil.year - 1, month: 12) : .month(year: civil.year, month: civil.month - 1)
        case .thisYear: return .year(containing: today)
        case .lastYear: return .year(StatisticsDay.civil(today).year - 1)
        case .allTime: return .allTime
        }
    }
}

@available(iOS 27.0, *)
enum ListenifyChartKind: String, AppEnum {
    case songs, artists, albums, genres, newArtists

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Chart"
    static let caseDisplayRepresentations: [ListenifyChartKind: DisplayRepresentation] = [
        .songs: "Top Songs",
        .artists: "Top Artists",
        .albums: "Top Albums",
        .genres: "Top Genres",
        .newArtists: DisplayRepresentation(title: "Newly Discovered Artists", subtitle: "Artists first heard in the period"),
    ]
}

// MARK: Audio

@available(iOS 27.0, *)
enum ListenifyAudioSetting: String, AppEnum {
    case equalizer, volumeNormalization, automaticTransitions, gapless, monoAudio, effectsBypass, losslessAudio, spatialAudio, autoplay, keepPitch

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Audio Setting"
    static let caseDisplayRepresentations: [ListenifyAudioSetting: DisplayRepresentation] = [
        .equalizer: DisplayRepresentation(title: "Equalizer", subtitle: "Applies the selected equalizer preset"),
        .volumeNormalization: DisplayRepresentation(title: "Volume Normalization", subtitle: "Plays songs at a similar loudness", synonyms: ["Normalization", "Sound Check"]),
        .automaticTransitions: DisplayRepresentation(title: "AutoMix", subtitle: "Blends one song into the next automatically", synonyms: ["Crossfade", "Automatic Transitions"]),
        .gapless: DisplayRepresentation(title: "Gapless Playback", subtitle: "Removes the silence between consecutive songs"),
        .monoAudio: DisplayRepresentation(title: "Mono Audio", subtitle: "Combines left and right channels"),
        .effectsBypass: DisplayRepresentation(title: "Bypass Effects", subtitle: "Temporarily turns every audio effect off"),
        .losslessAudio: DisplayRepresentation(title: "Lossless Audio", subtitle: "Prefers lossless playback for files that have it"),
        .spatialAudio: DisplayRepresentation(title: "Spatial Audio", subtitle: "Allows spatial rendering on supported outputs"),
        .autoplay: DisplayRepresentation(title: "Autoplay", subtitle: "Keeps playing related music when the queue ends"),
        .keepPitch: DisplayRepresentation(title: "Keep Pitch", subtitle: "Preserves pitch when playback speed changes"),
    ]
}

// MARK: Downloads

@available(iOS 27.0, *)
enum ListenifyDownloadControl: String, AppEnum {
    case pauseAll, resumeAll, retryFailed, cancelAll

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Download Control"
    static let caseDisplayRepresentations: [ListenifyDownloadControl: DisplayRepresentation] = [
        .pauseAll: DisplayRepresentation(title: "Pause Downloads", subtitle: "Pause every download that is queued or in progress"),
        .resumeAll: DisplayRepresentation(title: "Resume Downloads", subtitle: "Resume every paused download"),
        .retryFailed: DisplayRepresentation(title: "Retry Failed Downloads", subtitle: "Queue failed downloads again"),
        .cancelAll: DisplayRepresentation(title: "Cancel Downloads", subtitle: "Cancel every unfinished download; finished downloads are kept"),
    ]
}

// MARK: Clean Music

@available(iOS 27.0, *)
enum ListenifyCleanMusicSensitivity: String, AppEnum {
    case minimal, balanced, strict, maximum, custom

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Clean Music Sensitivity"
    static let caseDisplayRepresentations: [ListenifyCleanMusicSensitivity: DisplayRepresentation] = [
        .minimal: "Minimal",
        .balanced: "Balanced",
        .strict: "Strict",
        .maximum: "Maximum",
        .custom: "Custom",
    ]

    var value: CleanMusicSensitivity {
        switch self {
        case .minimal: .minimal
        case .balanced: .balanced
        case .strict: .strict
        case .maximum: .maximum
        case .custom: .custom
        }
    }

    init(_ value: CleanMusicSensitivity) {
        switch value {
        case .minimal: self = .minimal
        case .balanced: self = .balanced
        case .strict: self = .strict
        case .maximum: self = .maximum
        case .custom: self = .custom
        }
    }
}

@available(iOS 27.0, *)
enum ListenifyCleanMusicMethod: String, AppEnum {
    case adaptive, vocalRemoval, silence, beep

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Clean Music Method"
    static let caseDisplayRepresentations: [ListenifyCleanMusicMethod: DisplayRepresentation] = [
        .adaptive: DisplayRepresentation(title: "Adaptive", subtitle: "Choose the safest supported rendering"),
        .vocalRemoval: DisplayRepresentation(title: "Vocal Removal", subtitle: "Use separated vocals when available"),
        .silence: "Silence",
        .beep: "Beep",
    ]

    var value: CleanMusicProcessingMethod {
        switch self {
        case .adaptive: .adaptive
        case .vocalRemoval: .vocalRemoval
        case .silence: .silence
        case .beep: .beep
        }
    }

    init(_ value: CleanMusicProcessingMethod) {
        switch value {
        case .adaptive: self = .adaptive
        case .vocalRemoval: self = .vocalRemoval
        case .silence: self = .silence
        case .beep: self = .beep
        }
    }
}

// MARK: Navigation

@available(iOS 27.0, *)
enum ListenifyScreen: String, AppEnum {
    case home, search, library, nowPlaying, lyrics, queue
    case likedSongs, downloads, recentlyPlayed, playlists, albums, artists, imported
    case rewind, rewindReplay, listeningStreaks, listeningCharts, listeningCalendar
    case dj, radio, moodStations, madeForYou, rediscover, smartCollections, offlineMixes
    case social, sharedPlaylists, collaborativePlaylists, musicRooms, blend, friends
    case settings, playbackSettings, audioExperienceSettings, audioEffectsSettings, autoMixSettings
    case smartShuffleSettings, downloadSettings, lyricsSettings, singSettings, djVoiceSettings
    case musicMemorySettings, privacySettings, siriSettings, cleanMusicSettings, transfer

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listenify Screen"
    static let caseDisplayRepresentations: [ListenifyScreen: DisplayRepresentation] = [
        .home: "Home",
        .search: DisplayRepresentation(title: "Search", synonyms: ["Discover", "Browse"]),
        .library: "Library",
        .nowPlaying: DisplayRepresentation(title: "Now Playing", synonyms: ["Player"]),
        .lyrics: "Lyrics",
        .queue: DisplayRepresentation(title: "Queue", synonyms: ["Up Next"]),
        .likedSongs: DisplayRepresentation(title: "Liked Songs", synonyms: ["Favorites"]),
        .downloads: "Downloads",
        .recentlyPlayed: "Recently Played",
        .playlists: "Playlists",
        .albums: "Albums",
        .artists: "Artists",
        .imported: "Imported",
        .rewind: DisplayRepresentation(title: "Rewind", synonyms: ["Statistics", "Listening Statistics"]),
        .rewindReplay: DisplayRepresentation(title: "Rewind Replay", subtitle: "The yearly recap"),
        .listeningStreaks: "Listening Streaks",
        .listeningCharts: "Personal Charts",
        .listeningCalendar: "Listening Calendar",
        .dj: "DJ",
        .radio: "Radio",
        .moodStations: "Mood Stations",
        .madeForYou: "Made For You",
        .rediscover: "Rediscover",
        .smartCollections: "Smart Collections",
        .offlineMixes: "Offline Mixes",
        .social: "Social",
        .sharedPlaylists: "Shared Playlists",
        .collaborativePlaylists: "Collaborative Playlists",
        .musicRooms: "Music Rooms",
        .blend: "Blend",
        .friends: "Friends",
        .settings: "Settings",
        .playbackSettings: "Playback Settings",
        .audioExperienceSettings: "Audio Experience Settings",
        .audioEffectsSettings: DisplayRepresentation(title: "Audio Effects Settings", synonyms: ["Equalizer"]),
        .autoMixSettings: "AutoMix Settings",
        .smartShuffleSettings: "Smart Shuffle Settings",
        .downloadSettings: "Download Settings",
        .lyricsSettings: "Lyrics Settings",
        .singSettings: "Sing Settings",
        .djVoiceSettings: "DJ Voice Settings",
        .musicMemorySettings: "Music Memory Settings",
        .privacySettings: "Privacy Settings",
        .siriSettings: DisplayRepresentation(title: "Siri & Apple Intelligence", synonyms: ["Siri Tools", "Siri Settings"]),
        .cleanMusicSettings: DisplayRepresentation(title: "Clean Music Settings", synonyms: ["Clean Music", "Clean Mode"]),
        .transfer: DisplayRepresentation(title: "Transfer", subtitle: "Move playlists in from another service"),
    ]
}
