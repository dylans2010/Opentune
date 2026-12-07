import CryptoKit
import Foundation

public enum SyncDevicePlatform: String, Codable, Hashable, Sendable {
    case iOS
    case macOS
}

public struct PairedDevice: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var platform: SyncDevicePlatform
    public var pairedAt: Date
    public var lastSyncedAt: Date?
    public var sharedSecret: String

    public init(
        id: String,
        name: String,
        platform: SyncDevicePlatform,
        pairedAt: Date = Date(),
        lastSyncedAt: Date? = nil,
        sharedSecret: String
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.pairedAt = pairedAt
        self.lastSyncedAt = lastSyncedAt
        self.sharedSecret = sharedSecret
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, platform, pairedAt, lastSyncedAt, sharedSecret
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        platform = try c.decodeIfPresent(SyncDevicePlatform.self, forKey: .platform) ?? .iOS
        pairedAt = try c.decodeIfPresent(Date.self, forKey: .pairedAt) ?? Date()
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        sharedSecret = try c.decodeIfPresent(String.self, forKey: .sharedSecret) ?? ""
    }
}

public struct RemotePlaybackPresence: Codable, Hashable, Identifiable, Sendable {
    public var deviceID: String
    public var deviceName: String
    public var platform: SyncDevicePlatform
    public var videoId: String?
    public var title: String?
    public var artist: String?
    public var thumbnailURL: String?
    public var isPlaying: Bool
    public var position: Double
    public var duration: Double
    public var updatedAt: Date

    public var id: String { deviceID }

    public init(
        deviceID: String,
        deviceName: String,
        platform: SyncDevicePlatform,
        videoId: String? = nil,
        title: String? = nil,
        artist: String? = nil,
        thumbnailURL: String? = nil,
        isPlaying: Bool = false,
        position: Double = 0,
        duration: Double = 0,
        updatedAt: Date = Date()
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.platform = platform
        self.videoId = videoId
        self.title = title
        self.artist = artist
        self.thumbnailURL = thumbnailURL
        self.isPlaying = isPlaying
        self.position = position
        self.duration = duration
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case deviceID, deviceName, platform, videoId, title, artist, thumbnailURL, isPlaying, position, duration, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        platform = try c.decodeIfPresent(SyncDevicePlatform.self, forKey: .platform) ?? .iOS
        videoId = try c.decodeIfPresent(String.self, forKey: .videoId)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        thumbnailURL = try c.decodeIfPresent(String.self, forKey: .thumbnailURL)
        isPlaying = try c.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false
        position = try c.decodeIfPresent(Double.self, forKey: .position) ?? 0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

public struct DiscoveredSyncPeer: Identifiable, Hashable, Sendable {
    public var id: String
    public var deviceID: String
    public var name: String
    public var platform: SyncDevicePlatform

    public init(id: String, deviceID: String, name: String, platform: SyncDevicePlatform) {
        self.id = id
        self.deviceID = deviceID
        self.name = name
        self.platform = platform
    }
}

public struct LibraryPlaylist: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var description: String?
    public var songIds: [String]
    public var createdAt: Date
    public var updatedAt: Date
    public var folderId: String?
    public var customArtworkPath: String?
    public var transferID: String?
    /// Stable identity shared by both devices, so the same playlist is merged
    /// instead of duplicated when the two libraries meet.
    public var playlistKey: String

    public init(
        id: String,
        name: String,
        description: String? = nil,
        songIds: [String] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        folderId: String? = nil,
        customArtworkPath: String? = nil,
        transferID: String? = nil,
        playlistKey: String? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.songIds = songIds
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.folderId = folderId
        self.customArtworkPath = customArtworkPath
        self.transferID = transferID
        self.playlistKey = playlistKey ?? PlaylistIdentity.legacyKey(for: id)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, songIds, createdAt, updatedAt, folderId, customArtworkPath, transferID, playlistKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description)
        songIds = try c.decodeIfPresent([String].self, forKey: .songIds) ?? []
        let created = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        createdAt = created
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? created
        folderId = try c.decodeIfPresent(String.self, forKey: .folderId)
        customArtworkPath = try c.decodeIfPresent(String.self, forKey: .customArtworkPath)
        transferID = try c.decodeIfPresent(String.self, forKey: .transferID)
        let storedKey = try c.decodeIfPresent(String.self, forKey: .playlistKey)
        playlistKey = storedKey.flatMap { $0.isEmpty ? nil : $0 } ?? PlaylistIdentity.legacyKey(for: id)
    }

    /// Identity used while merging two documents: the content signature when
    /// the playlist has tracks (so copies created before keys existed still
    /// match), otherwise its stable key.
    public var mergeIdentity: String {
        if let signature = PlaylistIdentity.signature(name: name, songIds: songIds) {
            return "sig:\(signature)"
        }
        return "key:\(playlistKey)"
    }
}

public struct LibraryDocument: Codable, Hashable, Sendable {
    public var songs: [Song]
    public var playlists: [LibraryPlaylist]
    public var likedIds: [String]
    public var recent: [String]
    public var updatedAt: Date

    public init(
        songs: [Song] = [],
        playlists: [LibraryPlaylist] = [],
        likedIds: [String] = [],
        recent: [String] = [],
        updatedAt: Date = Date()
    ) {
        self.songs = songs
        self.playlists = playlists
        self.likedIds = likedIds
        self.recent = recent
        self.updatedAt = updatedAt
    }

    public init(snapshot: LibraryStore.Snapshot, updatedAt: Date = Date()) {
        var seenSongIds = Set<String>()
        var collectedSongs: [Song] = []
        let sources = snapshot.allLibrarySongs + snapshot.recent + snapshot.liked + snapshot.playlists.flatMap(\.songs)
        for song in sources where seenSongIds.insert(song.videoId).inserted {
            collectedSongs.append(song)
        }
        self.songs = collectedSongs
        self.playlists = snapshot.playlists.map { playlist in
            LibraryPlaylist(
                id: playlist.id,
                name: playlist.name,
                description: playlist.description,
                songIds: playlist.songs.map(\.videoId),
                createdAt: playlist.createdAt,
                updatedAt: playlist.updatedAt,
                folderId: playlist.folderId,
                customArtworkPath: playlist.customArtworkPath,
                transferID: playlist.transferID,
                playlistKey: playlist.playlistKey
            )
        }
        self.likedIds = snapshot.liked.map(\.videoId)
        self.recent = snapshot.recent.map(\.videoId)
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case songs, playlists, likedIds, recent, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []
        playlists = try c.decodeIfPresent([LibraryPlaylist].self, forKey: .playlists) ?? []
        likedIds = try c.decodeIfPresent([String].self, forKey: .likedIds) ?? []
        recent = try c.decodeIfPresent([String].self, forKey: .recent) ?? []
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

public struct SyncPayload: Codable, Sendable {
    public var library: LibraryDocument
    public var settings: BackupSettingsSnapshot?
    public var sentAt: Date
    public var senderName: String
    public var senderDeviceID: String

    public init(
        library: LibraryDocument,
        settings: BackupSettingsSnapshot? = nil,
        sentAt: Date = Date(),
        senderName: String,
        senderDeviceID: String
    ) {
        self.library = library
        self.settings = settings
        self.sentAt = sentAt
        self.senderName = senderName
        self.senderDeviceID = senderDeviceID
    }
}

public enum SyncWireMessage: Codable, Sendable {
    case hello(deviceID: String, name: String, platform: SyncDevicePlatform, protocolVersion: Int)
    /// X25519 public key + stable request ID. No secret ever travels in the clear.
    case pairRequest(
        requestID: String,
        deviceID: String,
        name: String,
        platform: SyncDevicePlatform,
        publicKey: Data,
        protocolVersion: Int
    )
    /// Sent before either user approves, so both screens can show the same code.
    case pairChallenge(
        requestID: String,
        deviceID: String,
        publicKey: Data,
        verificationCode: String,
        protocolVersion: Int
    )
    case pairResponse(
        requestID: String,
        accepted: Bool,
        deviceID: String,
        encryptedSecret: Data?,
        error: String?
    )
    case pairCancel(requestID: String, deviceID: String, reason: String?)
    case syncRequest(requestID: String, deviceID: String, authToken: String)
    case syncPayload(Data, deviceID: String)
    case syncAck(requestID: String, deviceID: String, syncedAt: Date)
    case presence(RemotePlaybackPresence, authToken: String)
}

public enum SyncAuth {
    public static func token(forDeviceID deviceID: String, sharedSecret: String) -> String {
        token(for: Data(deviceID.utf8), sharedSecret: sharedSecret)
    }

    /// HMAC over the actual message bytes, not just the device ID, so a captured
    /// token cannot be replayed against different content.
    public static func token(for payload: Data, sharedSecret: String) -> String {
        guard !sharedSecret.isEmpty else { return "" }
        let key = SymmetricKey(data: Data(sharedSecret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: payload, using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    public static func verify(token: String, deviceID: String, sharedSecret: String) -> Bool {
        guard !sharedSecret.isEmpty, !token.isEmpty else { return false }
        let expected = self.token(forDeviceID: deviceID, sharedSecret: sharedSecret)
        return constantTimeEqual(expected, token)
    }

    public static func verify(token: String, payload: Data, sharedSecret: String) -> Bool {
        guard !sharedSecret.isEmpty, !token.isEmpty else { return false }
        return constantTimeEqual(self.token(for: payload, sharedSecret: sharedSecret), token)
    }

    public static func generateSharedSecret() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64EncodedString()
    }

    private static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for idx in a.indices {
            difference |= a[idx] ^ b[idx]
        }
        return difference == 0
    }
}

public enum LibrarySyncMerger {
    public static func merge(local: LibraryDocument, remote: LibraryDocument) -> LibraryDocument {
        let mergedSongs = mergeSongs(local: local.songs, remote: remote.songs)
        let mergedPlaylists = mergePlaylists(local: local.playlists, remote: remote.playlists)
        let mergedLikedIds = unionPreservingOrder(local.likedIds, remote.likedIds)
        let mergedRecent = unionPreservingOrder(local.recent, remote.recent)

        return LibraryDocument(
            songs: mergedSongs,
            playlists: mergedPlaylists,
            likedIds: mergedLikedIds,
            recent: mergedRecent,
            updatedAt: max(local.updatedAt, remote.updatedAt)
        )
    }

    private static func mergeSongs(local: [Song], remote: [Song]) -> [Song] {
        var merged: [Song] = []
        var indexByID: [String: Int] = [:]

        for song in local {
            if let existingIndex = indexByID[song.videoId] {
                merged[existingIndex] = mergeSong(merged[existingIndex], with: song)
            } else {
                indexByID[song.videoId] = merged.count
                merged.append(song)
            }
        }

        for song in remote {
            if let existingIndex = indexByID[song.videoId] {
                merged[existingIndex] = mergeSong(merged[existingIndex], with: song)
            } else {
                indexByID[song.videoId] = merged.count
                merged.append(song)
            }
        }

        return merged
    }

    private static func mergeSong(_ lhs: Song, with rhs: Song) -> Song {
        let lhsScore = metadataCompletenessScore(lhs)
        let rhsScore = metadataCompletenessScore(rhs)
        let primary = rhsScore > lhsScore ? rhs : lhs
        let secondary = rhsScore > lhsScore ? lhs : rhs

        return Song(
            videoId: primary.videoId,
            title: primary.title.isEmpty ? secondary.title : primary.title,
            artist: primary.artist.isEmpty ? secondary.artist : primary.artist,
            thumbnailUrl: nonEmpty(primary.thumbnailUrl) ?? nonEmpty(secondary.thumbnailUrl),
            durationText: nonEmpty(primary.durationText) ?? nonEmpty(secondary.durationText),
            artistId: nonEmpty(primary.artistId) ?? nonEmpty(secondary.artistId),
            albumId: nonEmpty(primary.albumId) ?? nonEmpty(secondary.albumId),
            albumName: nonEmpty(primary.albumName) ?? nonEmpty(secondary.albumName),
            isVideo: primary.isVideo || secondary.isVideo,
            isExplicit: primary.isExplicit ?? secondary.isExplicit,
            localFileName: nonEmpty(primary.localFileName) ?? nonEmpty(secondary.localFileName),
            genre: nonEmpty(primary.genre) ?? nonEmpty(secondary.genre),
            releaseYear: primary.releaseYear ?? secondary.releaseYear,
            trackNumber: primary.trackNumber ?? secondary.trackNumber,
            discNumber: primary.discNumber ?? secondary.discNumber
        )
    }

    private static func metadataCompletenessScore(_ song: Song) -> Int {
        var score = 0
        if !song.title.isEmpty { score += 1 }
        if !song.artist.isEmpty { score += 1 }
        if nonEmpty(song.thumbnailUrl) != nil { score += 1 }
        if nonEmpty(song.durationText) != nil { score += 1 }
        if nonEmpty(song.artistId) != nil { score += 1 }
        if nonEmpty(song.albumId) != nil { score += 1 }
        if nonEmpty(song.albumName) != nil { score += 1 }
        if song.isExplicit != nil { score += 1 }
        if nonEmpty(song.genre) != nil { score += 1 }
        if song.releaseYear != nil { score += 1 }
        if song.trackNumber != nil { score += 1 }
        if song.discNumber != nil { score += 1 }
        return score
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private static func mergePlaylists(local: [LibraryPlaylist], remote: [LibraryPlaylist]) -> [LibraryPlaylist] {
        var merged: [LibraryPlaylist] = []
        var indexByID: [String: Int] = [:]

        for playlist in local + remote {
            if let existingIndex = indexByID[playlist.id] {
                merged[existingIndex] = mergePlaylist(merged[existingIndex], with: playlist)
            } else {
                indexByID[playlist.id] = merged.count
                merged.append(playlist)
            }
        }

        return collapseDuplicatePlaylists(merged)
    }

    /// Two devices can hold the same playlist under different record ids (each
    /// created it locally before syncing). Those copies share a content
    /// identity, so the merged document keeps one of them.
    private static func collapseDuplicatePlaylists(_ playlists: [LibraryPlaylist]) -> [LibraryPlaylist] {
        var kept: [LibraryPlaylist] = []
        var indexByIdentity: [String: Int] = [:]

        for playlist in playlists {
            let identity = playlist.mergeIdentity
            if let index = indexByIdentity[identity] {
                kept[index] = mergePlaylist(kept[index], with: playlist)
            } else {
                indexByIdentity[identity] = kept.count
                kept.append(playlist)
            }
        }

        return kept
    }

    private static func mergePlaylist(_ local: LibraryPlaylist, with remote: LibraryPlaylist) -> LibraryPlaylist {
        let remoteIsNewer = remote.updatedAt > local.updatedAt
        let chosenName: String
        let chosenDescription: String?

        if remoteIsNewer {
            chosenName = remote.name.isEmpty ? local.name : remote.name
            chosenDescription = nonEmpty(remote.description) ?? nonEmpty(local.description)
        } else {
            chosenName = local.name.isEmpty ? remote.name : local.name
            chosenDescription = nonEmpty(local.description) ?? nonEmpty(remote.description)
        }

        return LibraryPlaylist(
            id: local.id,
            name: chosenName,
            description: chosenDescription,
            songIds: unionPreservingOrder(local.songIds, remote.songIds),
            createdAt: min(local.createdAt, remote.createdAt),
            updatedAt: max(local.updatedAt, remote.updatedAt),
            folderId: remoteIsNewer ? (remote.folderId ?? local.folderId) : (local.folderId ?? remote.folderId),
            customArtworkPath: remoteIsNewer
                ? (remote.customArtworkPath ?? local.customArtworkPath)
                : (local.customArtworkPath ?? remote.customArtworkPath),
            transferID: local.transferID ?? remote.transferID,
            playlistKey: local.playlistKey.hasPrefix("plk-") ? remote.playlistKey : local.playlistKey
        )
    }

    private static func unionPreservingOrder(_ first: [String], _ second: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(first.count + second.count)
        for item in first where seen.insert(item).inserted {
            result.append(item)
        }
        for item in second where seen.insert(item).inserted {
            result.append(item)
        }
        return result
    }
}
