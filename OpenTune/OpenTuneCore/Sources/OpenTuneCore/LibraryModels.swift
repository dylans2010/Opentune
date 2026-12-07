import Foundation

public struct PlayRecord: Codable, Hashable, Sendable {
    public var song: Song
    public var playedAt: Date
    public var durationListenedMs: Int64?
    public var completed: Bool?

    public init(
        song: Song,
        playedAt: Date = Date(),
        durationListenedMs: Int64? = nil,
        completed: Bool? = nil
    ) {
        self.song = song
        self.playedAt = playedAt
        self.durationListenedMs = durationListenedMs
        self.completed = completed
    }
}

public struct SkipRecord: Codable, Hashable, Sendable {
    public var videoId: String
    public var skippedAt: Date
    public var positionMs: Int64

    public init(videoId: String, skippedAt: Date = Date(), positionMs: Int64) {
        self.videoId = videoId
        self.skippedAt = skippedAt
        self.positionMs = positionMs
    }
}

/// Identity rules shared by every path that can create or receive a playlist.
///
/// A playlist carries a `playlistKey` that is stable across devices, so the
/// same playlist arriving through device sync, account sync or a repeated
/// transfer can be recognised instead of being inserted a second time. Older
/// documents have no key, so `signature(name:songIds:)` — the normalised name
/// plus the exact track set — is the fallback that still catches copies made
/// before keys existed.
public enum PlaylistIdentity {
    /// A new, globally unique playlist identity.
    public static func makeKey() -> String {
        "pkey-" + UUID().uuidString.prefix(12).lowercased()
    }

    /// Identity for a playlist stored before keys existed. It is derived from
    /// the record id, so it stays the same every time the document is decoded.
    public static func legacyKey(for id: String) -> String {
        "plk-\(id)"
    }

    /// Content identity: normalised name plus the unique track ids in a
    /// stable order. Returns `nil` for an empty playlist — two empty playlists
    /// with the same name are never treated as copies.
    public static func signature(name: String, songIds: some Sequence<String>) -> String? {
        var seen = Set<String>()
        var ids: [String] = []
        for id in songIds where !id.isEmpty {
            if seen.insert(id).inserted { ids.append(id) }
        }
        guard !ids.isEmpty else { return nil }
        let cleanName = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return cleanName + "\u{1F}" + ids.sorted().joined(separator: ",")
    }
}

public struct LocalPlaylist: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var songs: [Song]
    public var createdAt: Date
    /// Last local metadata or membership edit. Sync uses it to resolve two
    /// devices that renamed or reordered the same playlist concurrently.
    public var updatedAt: Date
    public var description: String?
    public var folderId: String?
    public var customArtworkPath: String?
    public var transferID: String?
    public var isPinned: Bool
    /// Stable, device-independent identity. Two devices that ended up with
    /// the same playlist share it, so merging updates one record instead of
    /// adding a copy.
    public var playlistKey: String

    public init(
        id: String,
        name: String,
        songs: [Song],
        createdAt: Date,
        updatedAt: Date? = nil,
        description: String? = nil,
        folderId: String? = nil,
        customArtworkPath: String? = nil,
        transferID: String? = nil,
        isPinned: Bool = false,
        playlistKey: String? = nil
    ) {
        self.id = id
        self.name = name
        self.songs = songs
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.description = description
        self.folderId = folderId
        self.customArtworkPath = customArtworkPath
        self.transferID = transferID
        self.isPinned = isPinned
        self.playlistKey = playlistKey ?? PlaylistIdentity.legacyKey(for: id)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, songs, createdAt, updatedAt, description, folderId, customArtworkPath, transferID, isPinned, playlistKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        songs = try c.decode([Song].self, forKey: .songs)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        description = try c.decodeIfPresent(String.self, forKey: .description)
        folderId = try c.decodeIfPresent(String.self, forKey: .folderId)
        customArtworkPath = try c.decodeIfPresent(String.self, forKey: .customArtworkPath)
        transferID = try c.decodeIfPresent(String.self, forKey: .transferID)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        // Additive field: a library written before playlist identities keeps
        // loading, with a stable key derived from its record id.
        let storedKey = try c.decodeIfPresent(String.self, forKey: .playlistKey)
        playlistKey = storedKey.flatMap { $0.isEmpty ? nil : $0 } ?? PlaylistIdentity.legacyKey(for: id)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(songs, forKey: .songs)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(folderId, forKey: .folderId)
        try c.encodeIfPresent(customArtworkPath, forKey: .customArtworkPath)
        try c.encodeIfPresent(transferID, forKey: .transferID)
        try c.encode(isPinned, forKey: .isPinned)
        try c.encode(playlistKey, forKey: .playlistKey)
    }

    /// Content identity used to recognise copies that were made before
    /// playlist keys existed (or by a path that did not carry one).
    public var identitySignature: String? {
        PlaylistIdentity.signature(name: name, songIds: songs.map(\.videoId))
    }

    public var covers: [String] {
        var seen = Set<String>()
        var covers: [String] = []
        for song in songs {
            guard let url = song.thumbnailUrl, seen.insert(url).inserted else { continue }
            covers.append(url)
            if covers.count == 4 { break }
        }
        return covers
    }
}

public struct PlaylistFolder: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var createdAt: Date

    public init(id: String, name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

public struct SmartPlaylistRule: Codable, Hashable, Sendable {
    public enum Field: String, Codable, Hashable, CaseIterable, Sendable {
        case artist
        case album
        case genre
        case title
        case duration
        case playCount
        case skipCount
        case isLiked
        case isDownloaded
        case dateAdded
        case lastPlayed
        case releaseYear
        case listeningFrequency
        case recentlyDiscovered
    }

    public enum Comparison: String, Codable, Hashable, CaseIterable, Sendable {
        case equals
        case notEquals
        case contains
        case notContains
        case greaterThan
        case lessThan
        case atLeast
        case atMost
        case isTrue
        case isFalse
        case withinDays
        case olderThanDays
    }

    public var field: Field
    public var comparison: Comparison
    public var value: String

    public init(field: Field, comparison: Comparison, value: String = "") {
        self.field = field
        self.comparison = comparison
        self.value = value
    }
}

public struct SmartPlaylist: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var rules: [SmartPlaylistRule]
    public var matchAll: Bool
    public var createdAt: Date

    public init(
        id: String,
        name: String,
        rules: [SmartPlaylistRule],
        matchAll: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.rules = rules
        self.matchAll = matchAll
        self.createdAt = createdAt
    }
}

public struct EqualizerPreset: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var isBuiltIn: Bool
    public var preampDb: Float
    public var bands: [Float]

    public init(
        id: String,
        name: String,
        isBuiltIn: Bool = false,
        preampDb: Float = 0,
        bands: [Float]
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.preampDb = preampDb
        self.bands = bands
    }

    public static let builtInPresets: [EqualizerPreset] = [
        EqualizerPreset(id: "eq-flat", name: "Flat", isBuiltIn: true, preampDb: 0, bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EqualizerPreset(id: "eq-bass-boost", name: "Bass Boost", isBuiltIn: true, preampDb: -2, bands: [6, 5, 4, 2, 1, 0, 0, 0, 0, 0]),
        EqualizerPreset(id: "eq-bass-reducer", name: "Bass Reducer", isBuiltIn: true, preampDb: 0, bands: [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        EqualizerPreset(id: "eq-treble-boost", name: "Treble Boost", isBuiltIn: true, preampDb: -1, bands: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]),
        EqualizerPreset(id: "eq-vocal", name: "Vocal Enhancement", isBuiltIn: true, preampDb: -1, bands: [-2, -2, -1, 1, 4, 5, 4, 2, 0, -1]),
        EqualizerPreset(id: "eq-acoustic", name: "Acoustic", isBuiltIn: true, preampDb: 0, bands: [4, 3, 2, 1, 2, 2, 3, 4, 3, 2]),
        EqualizerPreset(id: "eq-electronic", name: "Electronic", isBuiltIn: true, preampDb: -2, bands: [5, 4, 1, 0, -2, 1, 2, 4, 5, 5]),
        EqualizerPreset(id: "eq-classical", name: "Classical", isBuiltIn: true, preampDb: 0, bands: [4, 3, 2, 1, -1, -1, 0, 2, 3, 4]),
        EqualizerPreset(id: "eq-jazz", name: "Jazz", isBuiltIn: true, preampDb: 0, bands: [3, 2, 1, 2, -1, -1, 0, 2, 3, 4]),
        EqualizerPreset(id: "eq-hip-hop", name: "Hip-Hop", isBuiltIn: true, preampDb: -2, bands: [5, 4, 2, 1, -1, -1, 1, 2, 3, 4]),
        EqualizerPreset(id: "eq-rock", name: "Rock", isBuiltIn: true, preampDb: -1, bands: [4, 3, 1, -1, -1, 1, 3, 4, 4, 3]),
        EqualizerPreset(id: "eq-pop", name: "Pop", isBuiltIn: true, preampDb: -1, bands: [-1, 2, 4, 4, 2, 0, -1, 1, 2, 3]),
        EqualizerPreset(id: "eq-dance", name: "Dance", isBuiltIn: true, preampDb: -2, bands: [6, 5, 2, 0, 1, 3, 4, 3, 2, 1]),
        EqualizerPreset(id: "eq-podcast", name: "Podcast", isBuiltIn: true, preampDb: 0, bands: [-4, -3, -1, 2, 4, 5, 4, 2, -1, -3]),
        EqualizerPreset(id: "eq-late-night", name: "Late Night", isBuiltIn: true, preampDb: -2, bands: [3, 2, 1, 0, 1, 2, 2, 1, 0, -1]),
    ]
}

public struct PlaybackSessionState: Codable, Hashable, Sendable {
    public var queue: [Song]
    public var index: Int
    public var position: Double
    public var shuffled: Bool
    public var repeatMode: String
    public var savedAt: Date
    public var queueState: QueueState?
    /// Catalog duration of the track at save time; used at restore to clamp
    /// the saved position and to reset completed tracks to 0.
    public var duration: Double
    /// Whether playback was active when the position was saved.
    public var wasPlaying: Bool

    public init(
        queue: [Song],
        index: Int,
        position: Double,
        shuffled: Bool,
        repeatMode: String,
        savedAt: Date = Date(),
        queueState: QueueState? = nil,
        duration: Double = 0,
        wasPlaying: Bool = false
    ) {
        self.queue = queue
        self.index = index
        self.position = position
        self.shuffled = shuffled
        self.repeatMode = repeatMode
        self.savedAt = savedAt
        self.queueState = queueState
        self.duration = duration
        self.wasPlaying = wasPlaying
    }

    private enum CodingKeys: String, CodingKey {
        case queue, index, position, shuffled, repeatMode, savedAt, queueState, duration, wasPlaying
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queue = try c.decode([Song].self, forKey: .queue)
        index = try c.decode(Int.self, forKey: .index)
        position = try c.decode(Double.self, forKey: .position)
        shuffled = try c.decode(Bool.self, forKey: .shuffled)
        repeatMode = try c.decode(String.self, forKey: .repeatMode)
        savedAt = try c.decode(Date.self, forKey: .savedAt)
        queueState = (try? c.decodeIfPresent(QueueState.self, forKey: .queueState)) ?? nil
        // Additive fields (AGENTS.md): sessions saved before this change
        // keep loading, with unknown duration / stopped state.
        duration = (try? c.decodeIfPresent(Double.self, forKey: .duration)) ?? 0
        wasPlaying = (try? c.decodeIfPresent(Bool.self, forKey: .wasPlaying)) ?? false
    }

    public var restoredQueue: QueueState {
        if let queueState, queueState.songs.map(\.videoId) == queue.map(\.videoId), !queueState.isEmpty {
            return queueState
        }
        return QueueState(songs: queue, index: index, shuffled: shuffled)
    }
}

public struct SavedCollection: Codable, Hashable, Identifiable, Sendable {
    public var browseId: String
    public var title: String
    public var subtitle: String
    public var thumbnailUrl: String?
    public var savedAt: Date

    public var id: String { browseId }

    public init(browseId: String, title: String, subtitle: String, thumbnailUrl: String?, savedAt: Date = Date()) {
        self.browseId = browseId
        self.title = title
        self.subtitle = subtitle
        self.thumbnailUrl = thumbnailUrl
        self.savedAt = savedAt
    }
}

public struct DownloadedSong: Codable, Hashable, Identifiable, Sendable {
    public var song: Song
    public var fileName: String
    public var bytes: Int64
    public var loudnessDb: Double?
    public var origin: DownloadOrigin?
    public var savedAt: Date

    public var id: String { song.videoId }

    public init(song: Song, fileName: String, bytes: Int64, loudnessDb: Double?, savedAt: Date = Date(), origin: DownloadOrigin? = nil) {
        self.origin = origin
        self.song = song
        self.fileName = fileName
        self.bytes = bytes
        self.loudnessDb = loudnessDb
        self.savedAt = savedAt
    }
}
