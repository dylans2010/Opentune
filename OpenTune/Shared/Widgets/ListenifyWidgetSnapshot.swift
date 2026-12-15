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
    var artworkFile: String?
    var isExplicit: Bool = false

    init(videoId: String, title: String, artist: String, artworkFile: String? = nil, isExplicit: Bool = false) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.artworkFile = artworkFile
        self.isExplicit = isExplicit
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
    var upNext: [ListenifyWidgetSong] = []
    var recent: [ListenifyWidgetSong] = []
    var topSongs: [ListenifyWidgetSong] = []
    var favorites: [ListenifyWidgetSong] = []
    var topArtistName: String?
    var topArtistPlays = 0
    var todayMinutes = 0
    var todayPlays = 0
    var streakDays = 0
    var totalHours = 0
    var likedCount = 0
    var downloadedCount = 0
    var downloadedMB = 0
    var songCount = 0
    var playlistCount = 0
    var djActive = false
    var updatedAt: Date = .distantPast

    static let empty = ListenifyWidgetSnapshot()

    var hasContent: Bool { updatedAt > .distantPast }

    static func read() -> ListenifyWidgetSnapshot {
        guard let data = SCControlStateManager.shared.groupDefaults?.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return .empty }
        return value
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
