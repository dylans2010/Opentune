import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
struct ListenifyEqualizerPreset: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Equalizer Preset"
    static let defaultQuery = ListenifyEqualizerPresetQuery()

    let id: String

    @Property(title: "Name", description: "Name of the equalizer preset, such as Bass Boost.")
    var name: String

    @Property(title: "Built In", description: "Whether the preset ships with Listenify rather than being created by the person.")
    var isBuiltIn: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: isBuiltIn ? "Built-in preset" : "Custom preset", image: .init(systemName: "slider.vertical.3"))
    }

    init(_ preset: EqualizerPreset) {
        id = preset.id
        name = preset.name
        isBuiltIn = preset.isBuiltIn
    }
}

@available(iOS 27.3, *)
struct ListenifyPlaylistFolder: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist Folder"
    static let defaultQuery = ListenifyPlaylistFolderQuery()

    let id: String

    @Property(title: "Name", description: "Name of the playlist folder.")
    var name: String

    @Property(title: "Playlist Count", description: "Number of playlists inside the folder.")
    var playlistCount: Int

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(playlistCount) playlists", image: .init(systemName: "folder"))
    }

    init(_ folder: PlaylistFolder, playlistCount: Int) {
        id = folder.id
        name = folder.name
        self.playlistCount = playlistCount
    }
}

/// What Listenify is playing right now. Returned by read-only status actions.
@available(iOS 27.3, *)
struct ListenifyNowPlaying: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Now Playing"

    @Property(title: "Song", description: "The song that is loaded in the player.")
    var song: ListenifySong?

    @Property(title: "Playing", description: "True while audio is playing, false while paused.")
    var isPlaying: Bool

    @Property(title: "Elapsed", description: "Seconds played of the current song.")
    var elapsedSeconds: Double

    @Property(title: "Remaining", description: "Seconds left in the current song.")
    var remainingSeconds: Double

    @Property(title: "Source", description: "Where playback started from, such as a playlist name, the DJ, or Liked Songs.")
    var source: String?

    @Property(title: "Shuffle", description: "The active shuffle mode.")
    var shuffle: ListenifyShuffleSetting

    @Property(title: "Repeat", description: "The active repeat mode.")
    var repeatMode: ListenifyRepeatMode

    @Property(title: "Up Next Count", description: "Number of songs waiting in the queue after the current one.")
    var upNextCount: Int

    @Property(title: "Radio Station", description: "Name of the internet radio station that is playing, when radio is playing instead of a song.")
    var radioStation: String?

    init() {
        song = nil
        isPlaying = false
        elapsedSeconds = 0
        remainingSeconds = 0
        source = nil
        shuffle = .off
        repeatMode = .off
        upNextCount = 0
        radioStation = nil
    }

    var displayRepresentation: DisplayRepresentation {
        if let song {
            return DisplayRepresentation(title: "\(song.title)", subtitle: "\(song.artistName)")
        }
        if let radioStation {
            return DisplayRepresentation(title: "\(radioStation)", subtitle: "Radio")
        }
        return DisplayRepresentation(title: "Nothing Playing")
    }
}

/// Real listening statistics for one period, calculated by the statistics store.
@available(iOS 27.3, *)
struct ListenifyListeningSummary: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listening Summary"

    @Property(title: "Period", description: "The period the numbers cover, such as This Month or 2026.")
    var period: String

    @Property(title: "Listening Minutes", description: "Minutes of real forward playback in the period.")
    var listeningMinutes: Int

    @Property(title: "Plays", description: "Number of plays in the period. A play is at least 30 seconds or half the track.")
    var plays: Int

    @Property(title: "Different Songs", description: "Number of distinct songs played in the period.")
    var uniqueSongs: Int

    @Property(title: "Different Artists", description: "Number of distinct artists played in the period.")
    var uniqueArtists: Int

    @Property(title: "Top Song", description: "Title and artist of the most-played song in the period.")
    var topSong: String?

    @Property(title: "Top Artist", description: "Name of the most-played artist in the period.")
    var topArtist: String?

    @Property(title: "Top Album", description: "Title of the most-played album in the period.")
    var topAlbum: String?

    @Property(title: "Top Genre", description: "Most-played genre in the period, counting only songs with genre metadata.")
    var topGenre: String?

    @Property(title: "Active Days", description: "Number of days in the period with at least one play.")
    var activeDays: Int

    @Property(title: "Current Streak", description: "Consecutive days up to today with at least one play.")
    var currentStreakDays: Int

    @Property(title: "Longest Streak", description: "Longest run of consecutive listening days ever recorded.")
    var longestStreakDays: Int

    @Property(title: "New Artists", description: "Names of artists first heard in the period, most played first.")
    var newArtists: [String]

    init() {
        period = ""
        listeningMinutes = 0
        plays = 0
        uniqueSongs = 0
        uniqueArtists = 0
        topSong = nil
        topArtist = nil
        topAlbum = nil
        topGenre = nil
        activeDays = 0
        currentStreakDays = 0
        longestStreakDays = 0
        newArtists = []
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(period)", subtitle: "\(listeningMinutes) minutes · \(plays) plays")
    }
}

@available(iOS 27.3, *)
struct ListenifyDownloadStatus: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Download Status"

    @Property(title: "Downloaded Songs", description: "Number of songs stored on this device.")
    var downloadedCount: Int

    @Property(title: "Active Downloads", description: "Downloads in progress right now.")
    var activeCount: Int

    @Property(title: "Queued Downloads", description: "Downloads waiting to start.")
    var queuedCount: Int

    @Property(title: "Paused Downloads", description: "Downloads the person paused.")
    var pausedCount: Int

    @Property(title: "Failed Downloads", description: "Downloads that stopped with an error and can be retried.")
    var failedCount: Int

    @Property(title: "Overall Progress", description: "Average progress of unfinished downloads, from 0 to 100 percent.")
    var progressPercent: Int

    @Property(title: "Storage Used", description: "Megabytes used by downloaded music.")
    var storageMegabytes: Int

    init() {
        downloadedCount = 0
        activeCount = 0
        queuedCount = 0
        pausedCount = 0
        failedCount = 0
        progressPercent = 0
        storageMegabytes = 0
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(downloadedCount) downloaded", subtitle: "\(activeCount + queuedCount) in progress")
    }
}
