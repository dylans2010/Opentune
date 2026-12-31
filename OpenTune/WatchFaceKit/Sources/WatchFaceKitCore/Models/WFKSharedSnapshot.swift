import Foundation

/// Compact playback facts cached for complications and Watch Face Mode. No
/// tokens, account ids or file paths live here.
public struct WFKPlaybackSnapshotData: Codable, Hashable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var artworkID: String?
    public var isPlaying: Bool
    public var position: Double?
    public var duration: Double?
    public var capturedAt: Date?
    public var isAvailableOffline: Bool

    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        artworkID: String? = nil,
        isPlaying: Bool = false,
        position: Double? = nil,
        duration: Double? = nil,
        capturedAt: Date? = nil,
        isAvailableOffline: Bool = false
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkID = artworkID
        self.isPlaying = isPlaying
        self.position = position
        self.duration = duration
        self.capturedAt = capturedAt
        self.isAvailableOffline = isAvailableOffline
    }

    private enum CodingKeys: String, CodingKey {
        case title, artist, album, artworkID, isPlaying, position, duration, capturedAt, isAvailableOffline
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        album = try c.decodeIfPresent(String.self, forKey: .album)
        artworkID = try c.decodeIfPresent(String.self, forKey: .artworkID)
        isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        position = try c.decodeIfPresent(Double.self, forKey: .position)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration)
        capturedAt = try c.decodeIfPresent(Date.self, forKey: .capturedAt)
        isAvailableOffline = try c.decodeIfPresent(Bool.self, forKey: .isAvailableOffline) ?? false
    }
}

public struct WFKLibrarySnapshotData: Codable, Hashable, Sendable {
    public var songCount: Int
    public var playlistCount: Int
    public var favoriteCount: Int
    public var downloadedCount: Int
    public var recentlyPlayedTitle: String?
    public var recentlyAddedTitle: String?
    public var favoritePlaylistName: String?
    public var lastSyncAt: Date?

    public init(
        songCount: Int = 0,
        playlistCount: Int = 0,
        favoriteCount: Int = 0,
        downloadedCount: Int = 0,
        recentlyPlayedTitle: String? = nil,
        recentlyAddedTitle: String? = nil,
        favoritePlaylistName: String? = nil,
        lastSyncAt: Date? = nil
    ) {
        self.songCount = songCount
        self.playlistCount = playlistCount
        self.favoriteCount = favoriteCount
        self.downloadedCount = downloadedCount
        self.recentlyPlayedTitle = recentlyPlayedTitle
        self.recentlyAddedTitle = recentlyAddedTitle
        self.favoritePlaylistName = favoritePlaylistName
        self.lastSyncAt = lastSyncAt
    }

    private enum CodingKeys: String, CodingKey {
        case songCount, playlistCount, favoriteCount, downloadedCount,
             recentlyPlayedTitle, recentlyAddedTitle, favoritePlaylistName, lastSyncAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        songCount = try c.decodeIfPresent(Int.self, forKey: .songCount) ?? 0
        playlistCount = try c.decodeIfPresent(Int.self, forKey: .playlistCount) ?? 0
        favoriteCount = try c.decodeIfPresent(Int.self, forKey: .favoriteCount) ?? 0
        downloadedCount = try c.decodeIfPresent(Int.self, forKey: .downloadedCount) ?? 0
        recentlyPlayedTitle = try c.decodeIfPresent(String.self, forKey: .recentlyPlayedTitle)
        recentlyAddedTitle = try c.decodeIfPresent(String.self, forKey: .recentlyAddedTitle)
        favoritePlaylistName = try c.decodeIfPresent(String.self, forKey: .favoritePlaylistName)
        lastSyncAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncAt)
    }
}

public struct WFKStatisticsSnapshotData: Codable, Hashable, Sendable {
    public var listenedMinutes: Int
    public var songsPlayed: Int
    public var currentStreakDays: Int
    public var topArtist: String?
    public var topSongTitle: String?
    public var topSongArtist: String?
    public var listenedTodayMinutes: Int
    public var playsToday: Int
    /// Minutes for the last seven days, oldest first.
    public var dailyMinutes: [Int]
    public var updatedAt: Date?

    public init(
        listenedMinutes: Int = 0,
        songsPlayed: Int = 0,
        currentStreakDays: Int = 0,
        topArtist: String? = nil,
        topSongTitle: String? = nil,
        topSongArtist: String? = nil,
        listenedTodayMinutes: Int = 0,
        playsToday: Int = 0,
        dailyMinutes: [Int] = [],
        updatedAt: Date? = nil
    ) {
        self.listenedMinutes = listenedMinutes
        self.songsPlayed = songsPlayed
        self.currentStreakDays = currentStreakDays
        self.topArtist = topArtist
        self.topSongTitle = topSongTitle
        self.topSongArtist = topSongArtist
        self.listenedTodayMinutes = listenedTodayMinutes
        self.playsToday = playsToday
        self.dailyMinutes = dailyMinutes
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case listenedMinutes, songsPlayed, currentStreakDays, topArtist, topSongTitle,
             topSongArtist, listenedTodayMinutes, playsToday, dailyMinutes, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        listenedMinutes = try c.decodeIfPresent(Int.self, forKey: .listenedMinutes) ?? 0
        songsPlayed = try c.decodeIfPresent(Int.self, forKey: .songsPlayed) ?? 0
        currentStreakDays = try c.decodeIfPresent(Int.self, forKey: .currentStreakDays) ?? 0
        topArtist = try c.decodeIfPresent(String.self, forKey: .topArtist)
        topSongTitle = try c.decodeIfPresent(String.self, forKey: .topSongTitle)
        topSongArtist = try c.decodeIfPresent(String.self, forKey: .topSongArtist)
        listenedTodayMinutes = try c.decodeIfPresent(Int.self, forKey: .listenedTodayMinutes) ?? 0
        playsToday = try c.decodeIfPresent(Int.self, forKey: .playsToday) ?? 0
        dailyMinutes = try c.decodeIfPresent([Int].self, forKey: .dailyMinutes) ?? []
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

public struct WFKDeviceSnapshotData: Codable, Hashable, Sendable {
    public var downloadActiveCount: Int
    public var downloadedCount: Int
    public var pendingTransfers: Int
    public var isPhoneReachable: Bool
    public var isPaired: Bool
    public var isOfflineReady: Bool
    public var syncStatusLabel: String?

    public init(
        downloadActiveCount: Int = 0,
        downloadedCount: Int = 0,
        pendingTransfers: Int = 0,
        isPhoneReachable: Bool = false,
        isPaired: Bool = false,
        isOfflineReady: Bool = false,
        syncStatusLabel: String? = nil
    ) {
        self.downloadActiveCount = downloadActiveCount
        self.downloadedCount = downloadedCount
        self.pendingTransfers = pendingTransfers
        self.isPhoneReachable = isPhoneReachable
        self.isPaired = isPaired
        self.isOfflineReady = isOfflineReady
        self.syncStatusLabel = syncStatusLabel
    }

    private enum CodingKeys: String, CodingKey {
        case downloadActiveCount, downloadedCount, pendingTransfers, isPhoneReachable,
             isPaired, isOfflineReady, syncStatusLabel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        downloadActiveCount = try c.decodeIfPresent(Int.self, forKey: .downloadActiveCount) ?? 0
        downloadedCount = try c.decodeIfPresent(Int.self, forKey: .downloadedCount) ?? 0
        pendingTransfers = try c.decodeIfPresent(Int.self, forKey: .pendingTransfers) ?? 0
        isPhoneReachable = try c.decodeIfPresent(Bool.self, forKey: .isPhoneReachable) ?? false
        isPaired = try c.decodeIfPresent(Bool.self, forKey: .isPaired) ?? false
        isOfflineReady = try c.decodeIfPresent(Bool.self, forKey: .isOfflineReady) ?? false
        syncStatusLabel = try c.decodeIfPresent(String.self, forKey: .syncStatusLabel)
    }
}

/// Snapshot shared through the App Group between the watch app, the widget
/// extension and (when available) the iPhone. It holds only what complications
/// and Watch Face Mode display; never credentials or library history.
public struct WFKSharedSnapshot: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var updatedAt: Date
    public var featureEnabled: Bool
    public var privacy: WFKComplicationPrivacy
    public var playback: WFKPlaybackSnapshotData?
    public var library: WFKLibrarySnapshotData?
    public var statistics: WFKStatisticsSnapshotData?
    public var device: WFKDeviceSnapshotData?
    public var activeFaceID: String?
    public var activeFaceName: String?
    public var favoriteTemplateIDs: [String]

    public init(
        schemaVersion: Int = WFKConstants.snapshotSchemaVersion,
        updatedAt: Date = Date(),
        featureEnabled: Bool = false,
        privacy: WFKComplicationPrivacy = .showDetails,
        playback: WFKPlaybackSnapshotData? = nil,
        library: WFKLibrarySnapshotData? = nil,
        statistics: WFKStatisticsSnapshotData? = nil,
        device: WFKDeviceSnapshotData? = nil,
        activeFaceID: String? = nil,
        activeFaceName: String? = nil,
        favoriteTemplateIDs: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.featureEnabled = featureEnabled
        self.privacy = privacy
        self.playback = playback
        self.library = library
        self.statistics = statistics
        self.device = device
        self.activeFaceID = activeFaceID
        self.activeFaceName = activeFaceName
        self.favoriteTemplateIDs = favoriteTemplateIDs
    }

    public static let empty = WFKSharedSnapshot()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, updatedAt, featureEnabled, privacy, playback, library,
             statistics, device, activeFaceID, activeFaceName, favoriteTemplateIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
        featureEnabled = try c.decodeIfPresent(Bool.self, forKey: .featureEnabled) ?? false
        privacy = try c.decodeIfPresent(WFKComplicationPrivacy.self, forKey: .privacy) ?? .showDetails
        playback = try c.decodeIfPresent(WFKPlaybackSnapshotData.self, forKey: .playback)
        library = try c.decodeIfPresent(WFKLibrarySnapshotData.self, forKey: .library)
        statistics = try c.decodeIfPresent(WFKStatisticsSnapshotData.self, forKey: .statistics)
        device = try c.decodeIfPresent(WFKDeviceSnapshotData.self, forKey: .device)
        activeFaceID = try c.decodeIfPresent(String.self, forKey: .activeFaceID)
        activeFaceName = try c.decodeIfPresent(String.self, forKey: .activeFaceName)
        favoriteTemplateIDs = try c.decodeIfPresent([String].self, forKey: .favoriteTemplateIDs) ?? []
    }
}
