import Foundation

/// Versioned manifest for an OpenTune backup archive (`manifest.json`).
///
/// The manifest is the archive's table of contents and the restore payload
/// for playlists and settings. It sits alongside `settings.json` (the same
/// `BackupSettingsSnapshot`, written out separately for tooling/human
/// readability) and `library.json` (the whole-library document from
/// `LibraryStore.exportBackup()` — its schema is additive-only and is NOT
/// modified here).
///
/// Decoding is additive per repo convention: every field after `format` and
/// `version` uses `decodeIfPresent`, and unknown fields are tolerated, so a
/// backup written by a newer app version still decodes here (the importer
/// then rejects it explicitly via `validated()` instead of crashing on an
/// unknown key).
public struct BackupManifest: Codable, Sendable {

    /// Format identifier stamped in every manifest.
    public static let formatIdentifier = "opentune.backup"
    /// The only manifest version this engine writes or accepts.
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    /// The exporting app's marketing version (e.g. "1.4.2"), informational.
    public var appVersion: String
    public var exportedAt: Date
    public var sourceDevice: BackupSourceDevice
    /// The settings payload (also written as `settings.json`).
    public var settings: BackupSettingsSnapshot
    /// The playlist payload. `library.json` still carries the full library
    /// document; this is the restore source for playlists.
    public var playlists: [BackupPlaylist]
    /// Bundled audio files, present only when the caller requested audio.
    /// Empty for a metadata-only backup.
    public var audio: [BackupAudioEntry]

    /// True when the backup bundles audio files.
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

    /// Rejects a manifest this engine cannot restore: wrong format, or a
    /// version newer than `currentVersion` (forward-incompatible by design —
    /// a newer format may carry fields whose meaning this build cannot know).
    /// Unknown *fields* are tolerated; an unknown *version* is not.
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

/// Source-device info for provenance only. Model and OS — never identifiers:
/// no device name, serial, UDID, account or advertising id may ever be added.
public struct BackupSourceDevice: Codable, Hashable, Sendable {
    /// e.g. "iPhone 13 Pro".
    public var model: String
    /// e.g. "iOS".
    public var osName: String
    /// e.g. "26.1".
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

/// One playlist in the backup. `sourcePlaylistId` is the id on the exporting
/// device (playlist ids are 8-char UUID prefixes); the importer mints new ids
/// and keeps this only as a provenance link. `transferID` is deliberately
/// dropped — it belongs to the retired transfer stack, not to a restore.
public struct BackupPlaylist: Codable, Hashable, Sendable {
    public var sourcePlaylistId: String
    public var name: String
    public var description: String?
    public var folder: BackupPlaylistFolder?
    public var createdAt: Date
    /// Ordered songs — full `Song` values, mapped to `BackupSong`.
    public var songs: [BackupSong]
    /// Archive path of the custom artwork JPEG, e.g. `artwork/<id>.jpg`.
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

    /// Maps a live playlist. Songs are mapped without ISRCs; the exporter
    /// should rebuild `songs` with `BackupSong(song:isrc:)` after resolving
    /// ISRCs via `ISRCResolver` where available.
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

/// One track inside a backed-up playlist.
///
/// Identity rules (from the library/export audit):
/// - Streamed tracks are identified by `videoId` and re-resolve from the
///   catalogue on import; the fallback metadata below is what the importer
///   shows (and falls back to) if a re-resolve fails.
/// - Local tracks use a device-local `videoId` (`local-<id>`) that CANNOT
///   re-resolve. Their audio file must be bundled when audio is included,
///   and `importedIdentity` carries the dedup fields for matching on import.
/// - ISRC is NOT in the `Song` model; the exporter resolves it via
///   `ISRCResolver` at export time when available and stores it explicitly.
/// - `transferID` is dropped.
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
    /// HTTPS only — `file://` (or any non-HTTPS) thumbnail URLs are dropped
    /// to `nil`, since a local path is meaningless on another device.
    public var thumbnailUrl: String?
    /// Resolved at export time via `ISRCResolver` when available.
    public var isrc: String?
    /// File name under `Imported/` for local tracks, e.g. `song.mp3`.
    /// Downloaded streamed audio is never bundled (it re-downloads by
    /// `videoId`), so streamed tracks never carry this.
    public var localFileName: String?
    /// Dedup identity for local tracks. Required for every local track
    /// (enforced by `BackupManifest.validated()`).
    public var importedIdentity: BackupImportedIdentity?

    /// A local track is one whose `videoId` is device-local (`local-<id>`)
    /// or which references a file under `Imported/`.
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

    /// Maps a live `Song`. Pass the export-time ISRC (from `ISRCResolver`)
    /// and, for local tracks, the identity built from the `Imported/` file.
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

    /// Keeps only `https:` URLs; everything else (notably `file://`) is nil.
    static func httpsOnly(_ urlString: String) -> String? {
        guard let url = URL(string: urlString), url.scheme == "https", url.host != nil else { return nil }
        return urlString
    }
}

/// Dedup identity for a local track, whose `videoId` is device-local and
/// cannot re-resolve on another device. Built by the exporter from the
/// `Imported/` file and its `Song`.
public struct BackupImportedIdentity: Codable, Hashable, Sendable {
    public var normalizedTitle: String
    public var normalizedArtist: String
    public var normalizedAlbum: String?
    /// Duration in whole seconds, rounded.
    public var durationSeconds: Int
    /// Size of the bundled audio file in bytes.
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

    /// Builds the identity for a local track. Returns `nil` for streamed
    /// tracks (they re-resolve by `videoId` and need no dedup identity).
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

    /// Lowercase, trim, collapse internal whitespace. Deliberately light:
    /// the importer compares these strings exactly, so both sides must agree
    /// on this one function.
    public static func normalize(_ value: String) -> String {
        value
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
    }
}

/// One audio file bundled in the archive. Only files from `Imported/` are
/// ever listed here — downloaded streamed audio is excluded by the exporter
/// (it re-downloads by `videoId` on import).
public struct BackupAudioEntry: Codable, Hashable, Sendable {
    /// Archive path, e.g. `audio/<videoId>.mp3`.
    public var archivePath: String
    /// The track this file restores.
    public var videoId: String
    public var byteSize: Int64
    /// Original file name under `Imported/`, for display/diagnostics.
    public var originalFileName: String?

    public init(archivePath: String, videoId: String, byteSize: Int64, originalFileName: String? = nil) {
        self.archivePath = archivePath
        self.videoId = videoId
        self.byteSize = byteSize
        self.originalFileName = originalFileName
    }
}
