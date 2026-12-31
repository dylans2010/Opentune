import Foundation

/// Screens a Listenify complication can open. Deep links always open the
/// Listenify watch app; no complication pretends to run a playback control
/// that watchOS does not give third-party complications.
public enum WFKWatchDestination: String, Codable, CaseIterable, Hashable, Sendable {
    case nowPlaying = "now-playing"
    case library = "library"
    case search = "search"
    case downloads = "downloads"
    case queue = "queue"
    case dj = "dj"
    case lyrics = "lyrics"
    case watchFaceMode = "watch-face-mode"
    case watchFaceList = "watch-face-list"
    case watchFaceInstall = "watch-face-install"
    case radio = "watch-face-radio"
    case statistics = "watch-face-statistics"
    case favorites = "watch-face-favorites"
    case recents = "watch-face-recents"
    case playlists = "watch-face-playlists"
    case quickPicks = "watch-face-quick-picks"
    case connection = "watch-face-connection"

    public var title: String {
        switch self {
        case .nowPlaying: return "Now Playing"
        case .library: return "Library"
        case .search: return "Search"
        case .downloads: return "Downloads"
        case .queue: return "Up Next"
        case .dj: return "DJ"
        case .lyrics: return "Lyrics"
        case .watchFaceMode: return "Watch Face Mode"
        case .watchFaceList: return "My Watch Faces"
        case .watchFaceInstall: return "Add Watch Face"
        case .radio: return "Radio"
        case .statistics: return "Listening Statistics"
        case .favorites: return "Favorites"
        case .recents: return "Recently Played"
        case .playlists: return "Playlists"
        case .quickPicks: return "Quick Picks"
        case .connection: return "Watch Connection"
        }
    }

    /// Path under `listenify://watch/`.
    public var path: String { rawValue }

    public var deepLinkURL: URL {
        URL(string: "listenify://watch/\(path)") ?? URL(string: "listenify://watch/now-playing")!
    }

    public init?(deepLinkURL url: URL) {
        guard url.scheme?.lowercased() == "listenify" || url.scheme?.lowercased() == "opentune" else { return nil }
        let host = (url.host ?? "").lowercased()
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let key = host == "watch" ? path : (path.isEmpty ? host : "\(host)/\(path)")
        guard let destination = WFKWatchDestination(rawValue: key) else { return nil }
        self = destination
    }
}

public enum WFKComplicationCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case playback
    case library
    case djDiscovery
    case statistics
    case deviceDownloads

    public var title: String {
        switch self {
        case .playback: return "Playback"
        case .library: return "Library"
        case .djDiscovery: return "DJ & Discovery"
        case .statistics: return "Statistics"
        case .deviceDownloads: return "Device & Downloads"
        }
    }

    public var symbol: String {
        switch self {
        case .playback: return "play.circle"
        case .library: return "music.note.list"
        case .djDiscovery: return "dot.radiowaves.left.and.right"
        case .statistics: return "chart.bar"
        case .deviceDownloads: return "arrow.down.circle"
        }
    }
}

/// Every Listenify complication supported by the WidgetKit extension.
///
/// None of these are interactive controls: tapping one opens the matching
/// Listenify watch screen (documented system behaviour for `widgetURL`).
public enum WFKComplicationKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    // Playback
    case nowPlaying = "playback.nowPlaying"
    case currentSong = "playback.currentSong"
    case currentArtist = "playback.currentArtist"
    case currentAlbum = "playback.currentAlbum"
    case albumArtwork = "playback.albumArtwork"
    case playbackStatus = "playback.status"
    case openPlayer = "playback.openPlayer"
    // Library
    case favorites = "library.favorites"
    case recentlyPlayed = "library.recentlyPlayed"
    case recentlyAdded = "library.recentlyAdded"
    case libraryShortcut = "library.shortcut"
    case playlistShortcut = "library.playlistShortcut"
    case downloadedMusic = "library.downloadedMusic"
    case offlineLibrary = "library.offlineLibrary"
    // DJ and discovery
    case launchDJ = "discovery.launchDJ"
    case smartShuffle = "discovery.smartShuffle"
    case musicDiscovery = "discovery.musicDiscovery"
    case quickPicks = "discovery.quickPicks"
    case internetRadio = "discovery.internetRadio"
    // Statistics
    case listeningTime = "statistics.listeningTime"
    case songsPlayed = "statistics.songsPlayed"
    case topArtist = "statistics.topArtist"
    case topSong = "statistics.topSong"
    case rewindSummary = "statistics.rewindSummary"
    case dailyListeningActivity = "statistics.dailyActivity"
    // Device and downloads
    case downloadStatus = "device.downloadStatus"
    case offlineAvailability = "device.offlineAvailability"
    case librarySyncStatus = "device.librarySyncStatus"
    case watchConnectionStatus = "device.watchConnection"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .nowPlaying: return "Now Playing"
        case .currentSong: return "Current Song"
        case .currentArtist: return "Current Artist"
        case .currentAlbum: return "Current Album"
        case .albumArtwork: return "Album Artwork"
        case .playbackStatus: return "Playback Status"
        case .openPlayer: return "Open Player"
        case .favorites: return "Favorites"
        case .recentlyPlayed: return "Recently Played"
        case .recentlyAdded: return "Recently Added"
        case .libraryShortcut: return "Library Shortcut"
        case .playlistShortcut: return "Playlist Shortcut"
        case .downloadedMusic: return "Downloaded Music"
        case .offlineLibrary: return "Offline Library"
        case .launchDJ: return "Launch DJ"
        case .smartShuffle: return "Smart Shuffle"
        case .musicDiscovery: return "Music Discovery"
        case .quickPicks: return "Quick Picks"
        case .internetRadio: return "Internet Radio"
        case .listeningTime: return "Listening Time"
        case .songsPlayed: return "Songs Played"
        case .topArtist: return "Top Artist"
        case .topSong: return "Top Song"
        case .rewindSummary: return "Rewind Summary"
        case .dailyListeningActivity: return "Daily Listening Activity"
        case .downloadStatus: return "Download Status"
        case .offlineAvailability: return "Offline Availability"
        case .librarySyncStatus: return "Library Sync Status"
        case .watchConnectionStatus: return "Listenify Watch Connection"
        }
    }

    public var shortTitle: String {
        switch self {
        case .nowPlaying: return "Playing"
        case .currentSong: return "Song"
        case .currentArtist: return "Artist"
        case .currentAlbum: return "Album"
        case .albumArtwork: return "Cover"
        case .playbackStatus: return "Status"
        case .openPlayer: return "Open"
        case .favorites: return "Favorites"
        case .recentlyPlayed: return "Recent"
        case .recentlyAdded: return "Added"
        case .libraryShortcut: return "Library"
        case .playlistShortcut: return "Playlist"
        case .downloadedMusic: return "Downloads"
        case .offlineLibrary: return "Offline"
        case .launchDJ: return "DJ"
        case .smartShuffle: return "Shuffle"
        case .musicDiscovery: return "Discover"
        case .quickPicks: return "Picks"
        case .internetRadio: return "Radio"
        case .listeningTime: return "Time"
        case .songsPlayed: return "Plays"
        case .topArtist: return "Top Artist"
        case .topSong: return "Top Song"
        case .rewindSummary: return "Rewind"
        case .dailyListeningActivity: return "Activity"
        case .downloadStatus: return "Downloads"
        case .offlineAvailability: return "Offline"
        case .librarySyncStatus: return "Sync"
        case .watchConnectionStatus: return "Watch"
        }
    }

    public var category: WFKComplicationCategory {
        switch self {
        case .nowPlaying, .currentSong, .currentArtist, .currentAlbum, .albumArtwork, .playbackStatus, .openPlayer:
            return .playback
        case .favorites, .recentlyPlayed, .recentlyAdded, .libraryShortcut, .playlistShortcut, .downloadedMusic, .offlineLibrary:
            return .library
        case .launchDJ, .smartShuffle, .musicDiscovery, .quickPicks, .internetRadio:
            return .djDiscovery
        case .listeningTime, .songsPlayed, .topArtist, .topSong, .rewindSummary, .dailyListeningActivity:
            return .statistics
        case .downloadStatus, .offlineAvailability, .librarySyncStatus, .watchConnectionStatus:
            return .deviceDownloads
        }
    }

    public var symbol: String {
        switch self {
        case .nowPlaying: return "waveform"
        case .currentSong: return "music.note"
        case .currentArtist: return "music.mic"
        case .currentAlbum: return "opticaldisc"
        case .albumArtwork: return "photo"
        case .playbackStatus: return "playpause.fill"
        case .openPlayer: return "play.circle.fill"
        case .favorites: return "heart.fill"
        case .recentlyPlayed: return "clock.arrow.circlepath"
        case .recentlyAdded: return "plus.circle"
        case .libraryShortcut: return "music.note.list"
        case .playlistShortcut: return "list.bullet"
        case .downloadedMusic: return "arrow.down.circle.fill"
        case .offlineLibrary: return "internaldrive"
        case .launchDJ: return "dot.radiowaves.left.and.right"
        case .smartShuffle: return "shuffle"
        case .musicDiscovery: return "sparkles"
        case .quickPicks: return "bolt.fill"
        case .internetRadio: return "radio.fill"
        case .listeningTime: return "clock.fill"
        case .songsPlayed: return "chart.bar.fill"
        case .topArtist: return "star.fill"
        case .topSong: return "music.note.house.fill"
        case .rewindSummary: return "gobackward"
        case .dailyListeningActivity: return "calendar"
        case .downloadStatus: return "arrow.down.to.line"
        case .offlineAvailability: return "checkmark.circle.fill"
        case .librarySyncStatus: return "arrow.triangle.2.circlepath"
        case .watchConnectionStatus: return "applewatch.radiowaves.left.and.right"
        }
    }

    /// WidgetKit families this complication can be rendered in.
    public var supportedFamilies: [WFKComplicationFamily] {
        switch self {
        case .nowPlaying, .playbackStatus:
            return [.circular, .rectangular, .inline, .corner]
        case .currentSong, .currentArtist, .openPlayer, .favorites, .libraryShortcut, .playlistShortcut,
             .launchDJ, .smartShuffle, .musicDiscovery, .internetRadio, .topArtist, .watchConnectionStatus:
            return [.circular, .rectangular, .corner]
        case .currentAlbum, .offlineLibrary, .quickPicks, .topSong, .rewindSummary:
            return [.rectangular, .inline]
        case .albumArtwork:
            return [.circular, .rectangular, .corner]
        case .recentlyPlayed, .downloadedMusic, .listeningTime, .songsPlayed, .downloadStatus, .offlineAvailability, .librarySyncStatus:
            return [.circular, .rectangular, .inline]
        case .recentlyAdded, .dailyListeningActivity:
            return [.rectangular, .inline]
        }
    }

    /// Screen opened when the complication is tapped.
    public var destination: WFKWatchDestination {
        switch self {
        case .nowPlaying, .currentSong, .currentArtist, .currentAlbum, .albumArtwork, .playbackStatus, .openPlayer, .topSong:
            return .nowPlaying
        case .favorites: return .favorites
        case .recentlyPlayed, .recentlyAdded: return .recents
        case .libraryShortcut: return .library
        case .playlistShortcut: return .playlists
        case .downloadedMusic, .downloadStatus: return .downloads
        case .offlineLibrary, .offlineAvailability: return .downloads
        case .launchDJ: return .dj
        case .smartShuffle: return .quickPicks
        case .musicDiscovery: return .search
        case .quickPicks: return .quickPicks
        case .internetRadio: return .radio
        case .listeningTime, .songsPlayed, .topArtist, .rewindSummary, .dailyListeningActivity:
            return .statistics
        case .librarySyncStatus, .watchConnectionStatus:
            return .connection
        }
    }

    /// All complications are launch-only. Kept as an explicit property so the
    /// UI never offers unsupported in-place playback buttons.
    public var isInteractive: Bool { false }

    public var deepLinkURL: URL { destination.deepLinkURL }

    public static func all(in category: WFKComplicationCategory) -> [WFKComplicationKind] {
        allCases.filter { $0.category == category }
    }
}
