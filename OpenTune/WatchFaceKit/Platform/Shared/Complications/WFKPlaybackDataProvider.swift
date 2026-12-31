import Foundation
import WatchFaceKitCore

/// Builds the playback section of the shared snapshot from the app's existing
/// playback state. No playback engine lives here; callers pass values from
/// `LWPlaybackManager` (watch) or `Player` (iPhone).
public enum WFKPlaybackDataProvider {
    public static let maxTextLength = 80

    public static func trimmed(_ value: String?, limit: Int = maxTextLength) -> String? {
        guard let value else { return nil }
        let collapsed = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(max(1, limit)))
    }

    public static func snapshot(
        title: String?,
        artist: String?,
        album: String?,
        artworkID: String?,
        isPlaying: Bool,
        position: Double?,
        duration: Double?,
        isAvailableOffline: Bool,
        capturedAt: Date = Date()
    ) -> WFKPlaybackSnapshotData {
        let cleanTitle = trimmed(title)
        let cleanDuration: Double? = {
            guard let duration, duration.isFinite, duration > 0 else { return nil }
            return duration
        }()
        let cleanPosition: Double? = {
            guard cleanTitle != nil, let position, position.isFinite, position >= 0 else { return nil }
            if let cleanDuration { return min(position, cleanDuration) }
            return position
        }()
        return WFKPlaybackSnapshotData(
            title: cleanTitle,
            artist: trimmed(artist),
            album: trimmed(album),
            artworkID: trimmed(artworkID, limit: 128),
            isPlaying: isPlaying && cleanTitle != nil,
            position: cleanPosition,
            duration: cleanDuration,
            capturedAt: capturedAt,
            isAvailableOffline: isAvailableOffline
        )
    }
}

/// Builds the library counts section of the shared snapshot. Counts come from
/// the existing library store or WSE watch snapshot; no new library index is
/// created here.
public enum WFKLibraryDataProvider {
    public static func snapshot(
        songCount: Int,
        playlistCount: Int,
        favoriteCount: Int,
        downloadedCount: Int,
        recentlyPlayedTitle: String? = nil,
        recentlyAddedTitle: String? = nil,
        favoritePlaylistName: String? = nil,
        lastSyncAt: Date? = nil
    ) -> WFKLibrarySnapshotData {
        WFKLibrarySnapshotData(
            songCount: max(0, songCount),
            playlistCount: max(0, playlistCount),
            favoriteCount: max(0, favoriteCount),
            downloadedCount: max(0, downloadedCount),
            recentlyPlayedTitle: WFKPlaybackDataProvider.trimmed(recentlyPlayedTitle),
            recentlyAddedTitle: WFKPlaybackDataProvider.trimmed(recentlyAddedTitle),
            favoritePlaylistName: WFKPlaybackDataProvider.trimmed(favoritePlaylistName),
            lastSyncAt: lastSyncAt
        )
    }
}

/// Builds the statistics section of the shared snapshot from Listenify's
/// existing listening statistics (Rewind). Values are clamped and day lists
/// trimmed to the last seven days.
public enum WFKStatisticsDataProvider {
    public static func snapshot(
        listenedMinutes: Int,
        songsPlayed: Int,
        currentStreakDays: Int = 0,
        topArtist: String? = nil,
        topSongTitle: String? = nil,
        topSongArtist: String? = nil,
        listenedTodayMinutes: Int = 0,
        playsToday: Int = 0,
        dailyMinutes: [Int] = [],
        updatedAt: Date = Date()
    ) -> WFKStatisticsSnapshotData {
        let cleanDaily = dailyMinutes.suffix(7).map { max(0, $0) }
        return WFKStatisticsSnapshotData(
            listenedMinutes: max(0, listenedMinutes),
            songsPlayed: max(0, songsPlayed),
            currentStreakDays: max(0, currentStreakDays),
            topArtist: WFKPlaybackDataProvider.trimmed(topArtist),
            topSongTitle: WFKPlaybackDataProvider.trimmed(topSongTitle),
            topSongArtist: WFKPlaybackDataProvider.trimmed(topSongArtist),
            listenedTodayMinutes: max(0, listenedTodayMinutes),
            playsToday: max(0, playsToday),
            dailyMinutes: Array(cleanDaily),
            updatedAt: updatedAt
        )
    }
}

/// Builds the device and download section of the shared snapshot from the
/// existing download manager / WSE engine state.
public enum WFKDeviceDataProvider {
    public static func snapshot(
        downloadActiveCount: Int,
        downloadedCount: Int,
        pendingTransfers: Int,
        isPhoneReachable: Bool,
        isPaired: Bool,
        isOfflineReady: Bool,
        syncStatusLabel: String? = nil
    ) -> WFKDeviceSnapshotData {
        WFKDeviceSnapshotData(
            downloadActiveCount: max(0, downloadActiveCount),
            downloadedCount: max(0, downloadedCount),
            pendingTransfers: max(0, pendingTransfers),
            isPhoneReachable: isPhoneReachable,
            isPaired: isPaired,
            isOfflineReady: isOfflineReady,
            syncStatusLabel: WFKPlaybackDataProvider.trimmed(syncStatusLabel)
        )
    }
}
