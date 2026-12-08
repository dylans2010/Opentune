import Foundation

public struct BackupManifest: Codable, Sendable {
    public static let formatIdentifier = "opentune.backup"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var appVersion: String
    public var exportedAt: Date
    public var sourceDevice: BackupSourceDevice
    public var settings: BackupSettingsSnapshot
    public var playlists: [BackupPlaylist]
    public var audio: [BackupAudioEntry]

    public var includesAudio: Bool { !audio.isEmpty }

    public init(
        format: String = formatIdentifier,
        version: Int = currentVersion,
        appVersion: String,
        exportedAt: Date = Date(),
        sourceDevice: BackupSourceDevice,
        settings: BackupSettingsSnapshot = BackupSettingsSnapshot(),
        playlists: [BackupPlaylist] = [],
        audio: [BackupAudioEntry] = []
    ) {
        self.format = format
        self.version = version
        self.appVersion = appVersion
        self.exportedAt = exportedAt
        self.sourceDevice = sourceDevice
        self.settings = settings
        self.playlists = playlists
        self.audio = audio
    }

    private enum CodingKeys: String, CodingKey {
        case format, version, appVersion, exportedAt, sourceDevice, settings, playlists, audio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            format: try c.decodeIfPresent(String.self, forKey: .format) ?? Self.formatIdentifier,
            version: try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion,
            appVersion: try c.decodeIfPresent(String.self, forKey: .appVersion) ?? "",
            exportedAt: try c.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date(),
            sourceDevice: (try? c.decode(BackupSourceDevice.self, forKey: .sourceDevice)) ?? BackupSourceDevice(),
            settings: (try? c.decode(BackupSettingsSnapshot.self, forKey: .settings)) ?? BackupSettingsSnapshot(),
            playlists: (try? c.decode([BackupPlaylist].self, forKey: .playlists)) ?? [],
            audio: (try? c.decode([BackupAudioEntry].self, forKey: .audio)) ?? []
        )
    }

    public func validated() throws {
        guard format == Self.formatIdentifier else {
            throw BackupManifestError.unsupportedFormat(format)
        }
        guard version == Self.currentVersion else {
            throw BackupManifestError.unsupportedVersion(version)
        }
        for playlist in playlists {
            for song in playlist.songs where song.isLocalTrack && song.importedIdentity == nil {
                throw BackupManifestError.localTrackWithoutIdentity(song.videoId)
            }
        }
        for entry in audio where entry.byteSize < 0 {
            throw BackupManifestError.invalidEntry("audio entry \(entry.archivePath) has a negative byte size")
        }
    }
}

public enum BackupManifestError: Error, Sendable {
    case unsupportedFormat(String)
    case unsupportedVersion(Int)
    case localTrackWithoutIdentity(String)
    case invalidEntry(String)
}

public struct BackupSourceDevice: Codable, Hashable, Sendable {
    public var model: String
    public var osName: String
    public var osVersion: String

    public init(model: String = "unknown", osName: String = "unknown", osVersion: String = "unknown") {
        self.model = model
        self.osName = osName
        self.osVersion = osVersion
    }

    private enum CodingKeys: String, CodingKey { case model, osName, osVersion }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            model: try c.decodeIfPresent(String.self, forKey: .model) ?? "unknown",
            osName: try c.decodeIfPresent(String.self, forKey: .osName) ?? "unknown",
            osVersion: try c.decodeIfPresent(String.self, forKey: .osVersion) ?? "unknown"
        )
    }
}

public struct BackupPlaylist: Codable, Hashable, Sendable {
    public var sourcePlaylistId: String
    public var name: String
    public var description: String?
    public var folder: BackupPlaylistFolder?
    public var createdAt: Date
    public var songs: [BackupSong]
    public var artworkEntry: String?
    public var artworkByteSize: Int64?

    public init(
        sourcePlaylistId: String,
        name: String,
        description: String? = nil,
        folder: BackupPlaylistFolder? = nil,
        createdAt: Date = Date(),
        songs: [BackupSong] = [],
        artworkEntry: String? = nil,
        artworkByteSize: Int64? = nil
    ) {
        self.sourcePlaylistId = sourcePlaylistId
        self.name = name
        self.description = description
        self.folder = folder
        self.createdAt = createdAt
        self.songs = songs
        self.artworkEntry = artworkEntry
        self.artworkByteSize = artworkByteSize
    }

    public init(_ playlist: LocalPlaylist, folder: PlaylistFolder?, artworkEntry: String? = nil, artworkByteSize: Int64? = nil) {
        self.init(
            sourcePlaylistId: playlist.id,
            name: playlist.name,
            description: playlist.description,
            folder: folder.map { BackupPlaylistFolder(id: $0.id, name: $0.name) },
            createdAt: playlist.createdAt,
            songs: playlist.songs.map { BackupSong($0) },
            artworkEntry: artworkEntry,
            artworkByteSize: artworkByteSize
        )
    }

    private enum CodingKeys: String, CodingKey {
        case sourcePlaylistId, name, description, folder, createdAt, songs, artworkEntry, artworkByteSize
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            sourcePlaylistId: try c.decodeIfPresent(String.self, forKey: .sourcePlaylistId) ?? "",
            name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
            description: try c.decodeIfPresent(String.self, forKey: .description),
            folder: try c.decodeIfPresent(BackupPlaylistFolder.self, forKey: .folder),
            createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(),
            songs: (try? c.decode([BackupSong].self, forKey: .songs)) ?? [],
            artworkEntry: try c.decodeIfPresent(String.self, forKey: .artworkEntry),
            artworkByteSize: try c.decodeIfPresent(Int64.self, forKey: .artworkByteSize)
        )
    }
}

public struct BackupPlaylistFolder: Codable, Hashable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct BackupSong: Codable, Hashable, Sendable {
    public var videoId: String
    public var title: String
    public var artist: String
    public var albumName: String?
    public var durationMs: Int64
    public var isExplicit: Bool?
    public var isVideo: Bool
    public var artistId: String?
    public var albumId: String?
    public var releaseYear: Int?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var genre: String?
    public var thumbnailUrl: String?
    public var isrc: String?
    public var localFileName: String?
    public var importedIdentity: BackupImportedIdentity?

    public var isLocalTrack: Bool { videoId.hasPrefix("local-") || localFileName != nil }

    public init(
        videoId: String,
        title: String,
        artist: String,
        albumName: String? = nil,
        durationMs: Int64 = 0,
        isExplicit: Bool? = nil,
        isVideo: Bool = false,
        artistId: String? = nil,
        albumId: String? = nil,
        releaseYear: Int? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        genre: String? = nil,
        thumbnailUrl: String? = nil,
        isrc: String? = nil,
        localFileName: String? = nil,
        importedIdentity: BackupImportedIdentity? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.albumName = albumName
        self.durationMs = durationMs
        self.isExplicit = isExplicit
        self.isVideo = isVideo
        self.artistId = artistId
        self.albumId = albumId
        self.releaseYear = releaseYear
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.genre = genre
        self.thumbnailUrl = thumbnailUrl.flatMap(Self.httpsOnly)
        self.isrc = isrc
        self.localFileName = localFileName
        self.importedIdentity = importedIdentity
    }

    public init(_ song: Song, isrc: String? = nil, importedIdentity: BackupImportedIdentity? = nil) {
        self.init(
            videoId: song.videoId,
            title: song.title,
            artist: song.artist,
            albumName: song.albumName,
            durationMs: song.durationMs,
            isExplicit: song.isExplicit,
            isVideo: song.isVideo,
            artistId: song.artistId,
            albumId: song.albumId,
            releaseYear: song.releaseYear,
            trackNumber: song.trackNumber,
            discNumber: song.discNumber,
            genre: song.genre,
            thumbnailUrl: song.thumbnailUrl,
            isrc: isrc,
            localFileName: song.localFileName,
            importedIdentity: importedIdentity
        )
    }

    private enum CodingKeys: String, CodingKey {
        case videoId, title, artist, albumName, durationMs, isExplicit, isVideo
        case artistId, albumId, releaseYear, trackNumber, discNumber, genre
        case thumbnailUrl, isrc, localFileName, importedIdentity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            videoId: try c.decodeIfPresent(String.self, forKey: .videoId) ?? "",
            title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
            artist: try c.decodeIfPresent(String.self, forKey: .artist) ?? "",
            albumName: try c.decodeIfPresent(String.self, forKey: .albumName),
            durationMs: try c.decodeIfPresent(Int64.self, forKey: .durationMs) ?? 0,
            isExplicit: try c.decodeIfPresent(Bool.self, forKey: .isExplicit),
            isVideo: try c.decodeIfPresent(Bool.self, forKey: .isVideo) ?? false,
            artistId: try c.decodeIfPresent(String.self, forKey: .artistId),
            albumId: try c.decodeIfPresent(String.self, forKey: .albumId),
            releaseYear: try c.decodeIfPresent(Int.self, forKey: .releaseYear),
            trackNumber: try c.decodeIfPresent(Int.self, forKey: .trackNumber),
            discNumber: try c.decodeIfPresent(Int.self, forKey: .discNumber),
            genre: try c.decodeIfPresent(String.self, forKey: .genre),
            thumbnailUrl: try c.decodeIfPresent(String.self, forKey: .thumbnailUrl),
            isrc: try c.decodeIfPresent(String.self, forKey: .isrc),
            localFileName: try c.decodeIfPresent(String.self, forKey: .localFileName),
            importedIdentity: try c.decodeIfPresent(BackupImportedIdentity.self, forKey: .importedIdentity)
        )
    }

    static func httpsOnly(_ urlString: String) -> String? {
        guard let url = URL(string: urlString), url.scheme == "https", url.host != nil else { return nil }
        return urlString
    }
}

public struct BackupImportedIdentity: Codable, Hashable, Sendable {
    public var normalizedTitle: String
    public var normalizedArtist: String
    public var normalizedAlbum: String?
    public var durationSeconds: Int
    public var byteSize: Int64

    public init(
        normalizedTitle: String,
        normalizedArtist: String,
        normalizedAlbum: String? = nil,
        durationSeconds: Int,
        byteSize: Int64
    ) {
        self.normalizedTitle = normalizedTitle
        self.normalizedArtist = normalizedArtist
        self.normalizedAlbum = normalizedAlbum
        self.durationSeconds = durationSeconds
        self.byteSize = byteSize
    }

    public static func make(for song: Song, byteSize: Int64) -> BackupImportedIdentity? {
        guard song.isLocalTrack else { return nil }
        return BackupImportedIdentity(
            normalizedTitle: normalize(song.title),
            normalizedArtist: normalize(song.artist),
            normalizedAlbum: song.albumName.map(normalize),
            durationSeconds: Int((Double(song.durationMs) / 1000).rounded()),
            byteSize: byteSize
        )
    }

    public static func normalize(_ value: String) -> String {
        value
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
    }
}

public struct BackupAudioEntry: Codable, Hashable, Sendable {
    public var archivePath: String
    public var videoId: String
    public var byteSize: Int64
    public var originalFileName: String?

    public init(archivePath: String, videoId: String, byteSize: Int64, originalFileName: String? = nil) {
        self.archivePath = archivePath
        self.videoId = videoId
        self.byteSize = byteSize
        self.originalFileName = originalFileName
    }
}
