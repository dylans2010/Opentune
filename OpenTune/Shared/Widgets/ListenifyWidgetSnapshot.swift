import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// One song as the home/lock-screen widgets render it.
struct ListenifyWidgetSong: Codable, Equatable, Sendable, Identifiable {
    var id: String { videoId }
    var videoId: String = ""
    var title: String = ""
    var artist: String = ""
    var albumName: String?
    var artworkFile: String?
    var isExplicit: Bool = false
    var playCount: Int = 0
    /// The artwork's dominant colour as "#RRGGBB". The Now Playing widget tints
    /// itself with it; nothing else in the app uses it.
    var accentHex: String?

    init(videoId: String, title: String, artist: String, albumName: String? = nil,
         artworkFile: String? = nil, isExplicit: Bool = false, playCount: Int = 0,
         accentHex: String? = nil) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.albumName = albumName
        self.artworkFile = artworkFile
        self.isExplicit = isExplicit
        self.playCount = playCount
        self.accentHex = accentHex
    }

    private enum CodingKeys: String, CodingKey {
        case videoId, title, artist, albumName, artworkFile, isExplicit, playCount, accentHex
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoId = try c.decodeIfPresent(String.self, forKey: .videoId) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        albumName = try c.decodeIfPresent(String.self, forKey: .albumName)
        artworkFile = try c.decodeIfPresent(String.self, forKey: .artworkFile)
        isExplicit = try c.decodeIfPresent(Bool.self, forKey: .isExplicit) ?? false
        playCount = try c.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex)
    }
}

/// Snapshot the app publishes into the app group; every widget family reads it.
struct ListenifyWidgetSnapshot: Codable, Equatable, Sendable {
    static let storageKey = "com.opentune.widgets.snapshot.v1"

    var nowPlaying: ListenifyWidgetSong?
    var isPlaying = false
    var positionSeconds: Double = 0
    var durationSeconds: Double = 0
    var positionUpdatedAt: Date = .distantPast
    var radioName: String?
    var shuffled = false
    var repeatMode = "off"
    var likedCurrent = false
    var djActive = false
    var sleepAt: Date?
    var upNext: [ListenifyWidgetSong] = []
    var recent: [ListenifyWidgetSong] = []
    var topSongs: [ListenifyWidgetSong] = []
    var favorites: [ListenifyWidgetSong] = []
    var topArtistName: String?
    var topArtistPlays = 0
    var todayMinutes = 0
    var todayPlays = 0
    var streakDays = 0
    var longestStreakDays = 0
    var totalHours = 0
    var likedCount = 0
    var downloadedCount = 0
    var downloadedMB = 0
    var songCount = 0
    var playlistCount = 0
    var updatedAt: Date = .distantPast

    static let empty = ListenifyWidgetSnapshot()

    var hasContent: Bool { updatedAt > .distantPast }
    var isRepeating: Bool { repeatMode != "off" }

    static func read() -> ListenifyWidgetSnapshot {
        guard let data = SCControlStateManager.shared.groupDefaults?.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return .empty }
        return value
    }
}

extension ListenifyWidgetSnapshot {
    private enum CodingKeys: String, CodingKey {
        case nowPlaying, isPlaying, positionSeconds, durationSeconds, positionUpdatedAt, radioName
        case shuffled, repeatMode, likedCurrent, djActive, sleepAt
        case upNext, recent, topSongs, favorites
        case topArtistName, topArtistPlays, todayMinutes, todayPlays, streakDays, longestStreakDays, totalHours
        case likedCount, downloadedCount, downloadedMB, songCount, playlistCount, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nowPlaying = try c.decodeIfPresent(ListenifyWidgetSong.self, forKey: .nowPlaying)
        isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        positionSeconds = try c.decodeIfPresent(Double.self, forKey: .positionSeconds) ?? 0
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        positionUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .positionUpdatedAt) ?? .distantPast
        radioName = try c.decodeIfPresent(String.self, forKey: .radioName)
        shuffled = try c.decodeIfPresent(Bool.self, forKey: .shuffled) ?? false
        repeatMode = try c.decodeIfPresent(String.self, forKey: .repeatMode) ?? "off"
        likedCurrent = try c.decodeIfPresent(Bool.self, forKey: .likedCurrent) ?? false
        djActive = try c.decodeIfPresent(Bool.self, forKey: .djActive) ?? false
        sleepAt = try c.decodeIfPresent(Date.self, forKey: .sleepAt)
        upNext = try c.decodeIfPresent([ListenifyWidgetSong].self, forKey: .upNext) ?? []
        recent = try c.decodeIfPresent([ListenifyWidgetSong].self, forKey: .recent) ?? []
        topSongs = try c.decodeIfPresent([ListenifyWidgetSong].self, forKey: .topSongs) ?? []
        favorites = try c.decodeIfPresent([ListenifyWidgetSong].self, forKey: .favorites) ?? []
        topArtistName = try c.decodeIfPresent(String.self, forKey: .topArtistName)
        topArtistPlays = try c.decodeIfPresent(Int.self, forKey: .topArtistPlays) ?? 0
        todayMinutes = try c.decodeIfPresent(Int.self, forKey: .todayMinutes) ?? 0
        todayPlays = try c.decodeIfPresent(Int.self, forKey: .todayPlays) ?? 0
        streakDays = try c.decodeIfPresent(Int.self, forKey: .streakDays) ?? 0
        longestStreakDays = try c.decodeIfPresent(Int.self, forKey: .longestStreakDays) ?? 0
        totalHours = try c.decodeIfPresent(Int.self, forKey: .totalHours) ?? 0
        likedCount = try c.decodeIfPresent(Int.self, forKey: .likedCount) ?? 0
        downloadedCount = try c.decodeIfPresent(Int.self, forKey: .downloadedCount) ?? 0
        downloadedMB = try c.decodeIfPresent(Int.self, forKey: .downloadedMB) ?? 0
        songCount = try c.decodeIfPresent(Int.self, forKey: .songCount) ?? 0
        playlistCount = try c.decodeIfPresent(Int.self, forKey: .playlistCount) ?? 0
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
    }
}

enum ListenifyWidgetArtwork {
    static func url(for file: String?) -> URL? {
        guard let file, !file.isEmpty else { return nil }
        return LiveActivityAppGroup.fileURL(named: file)
    }

    static func fileName(for videoId: String) -> String {
        LiveActivityArtworkCache.fileName(for: videoId)
    }
}

enum ListenifyWidgetKind {
    static let nowPlaying = "ListenifyWidget.nowPlaying"
    static let upNext = "ListenifyWidget.upNext"
    static let recentlyPlayed = "ListenifyWidget.recentlyPlayed"
    static let quickActions = "ListenifyWidget.quickActions"
    static let statistics = "ListenifyWidget.statistics"
    static let topTrack = "ListenifyWidget.topTrack"
    static let favorites = "ListenifyWidget.favorites"
    static let downloads = "ListenifyWidget.downloads"
    static let dj = "ListenifyWidget.dj"
    static let streak = "ListenifyWidget.streak"
    static let surprise = "ListenifyWidget.surprise"
    static let search = "ListenifyWidget.search"

    static let all: [String] = [
        nowPlaying, upNext, recentlyPlayed, quickActions, statistics, topTrack,
        favorites, downloads, dj, streak, surprise, search,
    ]
}
