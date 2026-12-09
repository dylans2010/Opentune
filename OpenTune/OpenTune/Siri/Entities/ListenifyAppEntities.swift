import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.0, *)
struct ListenifyEqualizerPreset: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Equalizer Preset"
    static let defaultQuery = ListenifyEqualizerPresetQuery()

    let id: String

    @Property(title: "Name")
    var name: String

    @Property(title: "Built In")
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

@available(iOS 27.0, *)
struct ListenifyPlaylistFolder: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist Folder"
    static let defaultQuery = ListenifyPlaylistFolderQuery()

    let id: String

    @Property(title: "Name")
    var name: String

    @Property(title: "Playlist Count")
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
@available(iOS 27.0, *)
struct ListenifyNowPlaying: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Now Playing"

    @Property(title: "Song")
    var song: ListenifySong?

    @Property(title: "Playing")
    var isPlaying: Bool

    @Property(title: "Elapsed")
    var elapsedSeconds: Double

    @Property(title: "Remaining")
    var remainingSeconds: Double

    @Property(title: "Source")
    var source: String?

    @Property(title: "Shuffle")
    var shuffle: ListenifyShuffleSetting

    @Property(title: "Repeat")
    var repeatMode: ListenifyRepeatMode

    @Property(title: "Up Next Count")
    var upNextCount: Int

    @Property(title: "Radio Station")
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
@available(iOS 27.0, *)
struct ListenifyListeningSummary: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Listening Summary"

    @Property(title: "Period")
    var period: String

    @Property(title: "Listening Minutes")
    var listeningMinutes: Int

    @Property(title: "Plays")
    var plays: Int

    @Property(title: "Different Songs")
    var uniqueSongs: Int

    @Property(title: "Different Artists")
    var uniqueArtists: Int

    @Property(title: "Top Song")
    var topSong: String?

    @Property(title: "Top Artist")
    var topArtist: String?

    @Property(title: "Top Album")
    var topAlbum: String?

    @Property(title: "Top Genre")
    var topGenre: String?

    @Property(title: "Active Days")
    var activeDays: Int

    @Property(title: "Current Streak")
    var currentStreakDays: Int

    @Property(title: "Longest Streak")
    var longestStreakDays: Int

    @Property(title: "New Artists")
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

@available(iOS 27.0, *)
struct ListenifyDownloadStatus: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Download Status"

    @Property(title: "Downloaded Songs")
    var downloadedCount: Int

    @Property(title: "Active Downloads")
    var activeCount: Int

    @Property(title: "Queued Downloads")
    var queuedCount: Int

    @Property(title: "Paused Downloads")
    var pausedCount: Int

    @Property(title: "Failed Downloads")
    var failedCount: Int

    @Property(title: "Overall Progress")
    var progressPercent: Int

    @Property(title: "Storage Used")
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
