import Foundation

// MARK: - Device identity and capabilities

public enum WSEDeviceRole: String, Codable, Sendable {
    case iPhone
    case watch
}

public struct WSEDeviceIdentity: Codable, Sendable, Equatable {
    public var installationID: String
    public var deviceName: String
    public var modelIdentifier: String?
    public var systemVersion: String
    public var appVersion: String
    public var buildNumber: String
    public var role: WSEDeviceRole
    public var pairedAt: Date?
    public var lastSeenAt: Date?
    public var lastSyncAt: Date?

    public init(
        installationID: String,
        deviceName: String,
        modelIdentifier: String? = nil,
        systemVersion: String,
        appVersion: String,
        buildNumber: String,
        role: WSEDeviceRole,
        pairedAt: Date? = nil,
        lastSeenAt: Date? = nil,
        lastSyncAt: Date? = nil
    ) {
        self.installationID = installationID
        self.deviceName = deviceName
        self.modelIdentifier = modelIdentifier
        self.systemVersion = systemVersion
        self.appVersion = appVersion
        self.buildNumber = buildNumber
        self.role = role
        self.pairedAt = pairedAt
        self.lastSeenAt = lastSeenAt
        self.lastSyncAt = lastSyncAt
    }
}

public struct WSECapabilities: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var schemaVersion: Int
    public var supportsDeltaSync: Bool
    public var supportsBidirectionalSync: Bool
    public var supportsSnapshotSegments: Bool
    public var supportsArtworkTransfers: Bool
    public var supportsAudioTransfers: Bool
    public var supportsCompression: [WSECompressionAlgorithm]
    public var maximumSnapshotSegmentBytes: Int
    public var availableStorageBytes: Int64
    /// Optional so credentials persisted by older builds still decode.
    /// True only when both peers ship the inline-snapshot fast path.
    public var supportsInlineSnapshots: Bool?

    public init(
        protocolVersion: Int = WSEConstants.protocolVersion,
        schemaVersion: Int = WSEConstants.schemaVersion,
        supportsDeltaSync: Bool = true,
        supportsBidirectionalSync: Bool = true,
        supportsSnapshotSegments: Bool = true,
        supportsArtworkTransfers: Bool = true,
        supportsAudioTransfers: Bool = true,
        supportsCompression: [WSECompressionAlgorithm] = WSECompressionAlgorithm.allCases,
        maximumSnapshotSegmentBytes: Int = WSEConstants.snapshotSegmentBytes,
        availableStorageBytes: Int64 = 0,
        supportsInlineSnapshots: Bool? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.schemaVersion = schemaVersion
        self.supportsDeltaSync = supportsDeltaSync
        self.supportsBidirectionalSync = supportsBidirectionalSync
        self.supportsSnapshotSegments = supportsSnapshotSegments
        self.supportsArtworkTransfers = supportsArtworkTransfers
        self.supportsAudioTransfers = supportsAudioTransfers
        self.supportsCompression = supportsCompression
        self.maximumSnapshotSegmentBytes = maximumSnapshotSegmentBytes
        self.availableStorageBytes = availableStorageBytes
        self.supportsInlineSnapshots = supportsInlineSnapshots
    }

    /// Picks the protocol version, schema version and compression shared by
    /// both devices. Fails when there is no common version.
    public static func negotiate(local: WSECapabilities, remote: WSECapabilities) throws -> WSECapabilities {
        let protocolVersion = min(local.protocolVersion, remote.protocolVersion)
        guard protocolVersion >= WSEConstants.minimumSupportedProtocolVersion else {
            throw WSEError.unsupportedProtocolVersion(protocolVersion)
        }
        let schemaVersion = min(local.schemaVersion, remote.schemaVersion)
        let sharedCompression = local.supportsCompression.filter { remote.supportsCompression.contains($0) }
        guard !sharedCompression.isEmpty else { throw WSEError.compressionUnsupported }
        return WSECapabilities(
            protocolVersion: protocolVersion,
            schemaVersion: schemaVersion,
            supportsDeltaSync: local.supportsDeltaSync && remote.supportsDeltaSync,
            supportsBidirectionalSync: local.supportsBidirectionalSync && remote.supportsBidirectionalSync,
            supportsSnapshotSegments: local.supportsSnapshotSegments && remote.supportsSnapshotSegments,
            supportsArtworkTransfers: local.supportsArtworkTransfers && remote.supportsArtworkTransfers,
            supportsAudioTransfers: local.supportsAudioTransfers && remote.supportsAudioTransfers,
            supportsCompression: sharedCompression,
            maximumSnapshotSegmentBytes: min(local.maximumSnapshotSegmentBytes, remote.maximumSnapshotSegmentBytes),
            availableStorageBytes: 0,
            supportsInlineSnapshots: (local.supportsInlineSnapshots ?? false) && (remote.supportsInlineSnapshots ?? false)
        )
    }
}

// MARK: - State machine

public enum WSESyncState: String, Codable, Sendable, CaseIterable {
    case unpaired
    case awaitingPairing
    case verifyingPairing
    case paired
    case preparingSnapshot
    case compressingSnapshot
    case queuedForTransfer
    case transferringSnapshot
    case validatingSnapshot
    case importingSnapshot
    case awaitingAcknowledgment
    case applyingPendingChanges
    case synchronized
    case waitingForConnectivity
    case waitingForExecution
    case recovering
    case failed

    public var isPairedState: Bool {
        switch self {
        case .unpaired, .awaitingPairing, .verifyingPairing:
            return false
        default:
            return true
        }
    }

    public var title: String {
        switch self {
        case .unpaired: return "Not Paired"
        case .awaitingPairing: return "Waiting for Pairing"
        case .verifyingPairing: return "Checking Pairing"
        case .paired: return "Paired"
        case .preparingSnapshot: return "Preparing Library"
        case .compressingSnapshot: return "Compressing Library"
        case .queuedForTransfer: return "Queued for Transfer"
        case .transferringSnapshot: return "Transferring Library"
        case .validatingSnapshot: return "Checking Library"
        case .importingSnapshot: return "Importing Library"
        case .awaitingAcknowledgment: return "Waiting for Apple Watch"
        case .applyingPendingChanges: return "Applying Changes"
        case .synchronized: return "Up to Date"
        case .waitingForConnectivity: return "Waiting for Connection"
        case .waitingForExecution: return "Waiting to Continue"
        case .recovering: return "Recovering"
        case .failed: return "Needs Attention"
        }
    }

    /// True while the state is an active bootstrap/transfer step.
    public var isWorking: Bool {
        switch self {
        case .preparingSnapshot, .compressingSnapshot, .queuedForTransfer,
             .transferringSnapshot, .validatingSnapshot, .importingSnapshot,
             .awaitingAcknowledgment, .applyingPendingChanges:
            return true
        default:
            return false
        }
    }

    /// Pure state machine. Only listed events are accepted; an unknown pair
    /// returns nil so the caller never moves to an invented state.
    public static func transition(from state: WSESyncState, event: WSESyncEvent) -> WSESyncState? {
        switch (state, event) {
        case (_, .beginPairing): return .awaitingPairing
        case (.awaitingPairing, .pairingResponseReceived), (.awaitingPairing, .pairingRequested): return .verifyingPairing
        case (.verifyingPairing, .pairingApproved), (.awaitingPairing, .pairingApproved): return .paired
        case (.verifyingPairing, .pairingRejected), (.awaitingPairing, .pairingRejected): return .awaitingPairing
        case (_, .pairingRevoked): return .unpaired
        case (.paired, .bootstrapStarted), (.synchronized, .bootstrapStarted),
             (.waitingForExecution, .bootstrapStarted), (.waitingForConnectivity, .bootstrapStarted),
             (.failed, .bootstrapStarted), (.applyingPendingChanges, .bootstrapStarted),
             (.recovering, .bootstrapStarted), (.awaitingAcknowledgment, .bootstrapStarted):
            return .preparingSnapshot
        case (.preparingSnapshot, .snapshotPrepared): return .compressingSnapshot
        case (.compressingSnapshot, .snapshotCompressed), (.preparingSnapshot, .snapshotCompressed): return .queuedForTransfer
        case (.queuedForTransfer, .transferStarted), (.waitingForExecution, .transferStarted): return .transferringSnapshot
        case (.transferringSnapshot, .transferCompleted), (.queuedForTransfer, .transferCompleted): return .awaitingAcknowledgment
        case (.awaitingAcknowledgment, .receiptValidating): return .validatingSnapshot
        case (.validatingSnapshot, .validationPassed): return .importingSnapshot
        case (.importingSnapshot, .importCommitted), (.validatingSnapshot, .importCommitted): return .applyingPendingChanges
        case (.applyingPendingChanges, .changesApplied), (.synchronized, .changesApplied): return .synchronized
        case (.awaitingAcknowledgment, .acknowledged), (.transferringSnapshot, .acknowledged): return .applyingPendingChanges
        case (_, .connectionLost) where state.isPairedState && state != .unpaired: return .waitingForConnectivity
        case (.waitingForConnectivity, .connectionRestored):
            return .synchronized
        case (_, .executionEnded) where state.isWorking: return .waitingForExecution
        case (.waitingForExecution, .executionGranted): return .applyingPendingChanges
        case (_, .failure) where state.isPairedState: return .failed
        case (_, .recoveryStarted): return state.isPairedState ? .recovering : nil
        case (.recovering, .connectionRestored), (.recovering, .acknowledged): return .applyingPendingChanges
        case (.failed, .retry), (.waitingForConnectivity, .transferStarted): return .paired
        default: return nil
        }
    }
}

public enum WSESyncEvent: String, Codable, Sendable {
    case beginPairing
    case pairingRequested
    case pairingResponseReceived
    case pairingApproved
    case pairingRejected
    case pairingRevoked
    case bootstrapStarted
    case snapshotPrepared
    case snapshotCompressed
    case transferStarted
    case transferCompleted
    case receiptValidating
    case validationPassed
    case importCommitted
    case acknowledged
    case changesApplied
    case connectionLost
    case connectionRestored
    case executionEnded
    case executionGranted
    case failure
    case recoveryStarted
    case retry
}

/// Persisted summary of the synchronization state. Separate from pairing,
/// connection and transfer records on purpose.
public struct WSESyncStatusRecord: Codable, Sendable, Equatable {
    public var state: WSESyncState
    public var libraryRevision: Int64
    public var watchRevision: Int64
    public var lastSyncAt: Date?
    public var lastSnapshotID: String?
    public var lastError: String?
    public var updatedAt: Date

    public init(
        state: WSESyncState = .unpaired,
        libraryRevision: Int64 = 0,
        watchRevision: Int64 = 0,
        lastSyncAt: Date? = nil,
        lastSnapshotID: String? = nil,
        lastError: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.state = state
        self.libraryRevision = libraryRevision
        self.watchRevision = watchRevision
        self.lastSyncAt = lastSyncAt
        self.lastSnapshotID = lastSnapshotID
        self.lastError = lastError
        self.updatedAt = updatedAt
    }

    @discardableResult
    public mutating func apply(_ event: WSESyncEvent, at date: Date = Date()) -> Bool {
        guard let next = WSESyncState.transition(from: state, event: event) else { return false }
        state = next
        updatedAt = date
        return true
    }
}

// MARK: - Library model

public struct WSESongRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    public var durationMs: Int
    public var artworkID: String?
    public var providerID: String
    public var isExplicit: Bool
    public var isLocal: Bool
    public var isAvailableOffline: Bool
    public var addedAt: Date?
    public var playCount: Int
    public var lastPlayedAt: Date?

    public init(
        id: String,
        title: String,
        artist: String,
        album: String = "",
        durationMs: Int = 0,
        artworkID: String? = nil,
        providerID: String = "listenify",
        isExplicit: Bool = false,
        isLocal: Bool = false,
        isAvailableOffline: Bool = false,
        addedAt: Date? = nil,
        playCount: Int = 0,
        lastPlayedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.artworkID = artworkID
        self.providerID = providerID
        self.isExplicit = isExplicit
        self.isLocal = isLocal
        self.isAvailableOffline = isAvailableOffline
        self.addedAt = addedAt
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
    }
}

public struct WSEPlaylistRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var descriptionText: String?
    public var songIDs: [String]
    public var artworkPath: String?
    public var folderID: String?
    public var createdAt: Date?
    public var updatedAt: Date?
    /// Optional so snapshots from older builds still decode.
    public var isPinned: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, name, descriptionText, songIDs, artworkPath, folderID, createdAt, updatedAt, isPinned
    }

    public init(
        id: String,
        name: String,
        descriptionText: String? = nil,
        songIDs: [String] = [],
        artworkPath: String? = nil,
        folderID: String? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        isPinned: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.descriptionText = descriptionText
        self.songIDs = songIDs
        self.artworkPath = artworkPath
        self.folderID = folderID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isPinned = isPinned
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        descriptionText = try c.decodeIfPresent(String.self, forKey: .descriptionText)
        songIDs = try c.decodeIfPresent([String].self, forKey: .songIDs) ?? []
        artworkPath = try c.decodeIfPresent(String.self, forKey: .artworkPath)
        folderID = try c.decodeIfPresent(String.self, forKey: .folderID)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned)
    }
}

public struct WSEPlaylistFolderRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var playlistIDs: [String]

    public init(id: String, name: String, playlistIDs: [String] = []) {
        self.id = id
        self.name = name
        self.playlistIDs = playlistIDs
    }
}

public struct WSEPlayHistoryRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var songID: String
    public var playedAt: Date

    public init(id: String = UUID().uuidString, songID: String, playedAt: Date) {
        self.id = id
        self.songID = songID
        self.playedAt = playedAt
    }
}

public struct WSEPlaybackPreferences: Codable, Sendable, Equatable {
    public var playbackMode: String
    public var shuffleEnabled: Bool
    public var repeatMode: String
    public var volume: Double?
    public var crossfadeSeconds: Double?
    public var extra: [String: String]

    public init(
        playbackMode: String = "companion",
        shuffleEnabled: Bool = false,
        repeatMode: String = "off",
        volume: Double? = nil,
        crossfadeSeconds: Double? = nil,
        extra: [String: String] = [:]
    ) {
        self.playbackMode = playbackMode
        self.shuffleEnabled = shuffleEnabled
        self.repeatMode = repeatMode
        self.volume = volume
        self.crossfadeSeconds = crossfadeSeconds
        self.extra = extra
    }
}

/// Complete library state. Songs are stored once; playlists reference song
/// ids so a song in five playlists is never duplicated.
public struct WSESongLibrarySnapshot: Codable, Sendable, Equatable {
    public var revision: Int64
    public var generatedAt: Date
    public var songs: [WSESongRecord]
    public var playlists: [WSEPlaylistRecord]
    public var folders: [WSEPlaylistFolderRecord]
    public var favoriteSongIDs: [String]
    public var savedAlbums: [String]
    public var savedArtists: [String]
    public var recentlyPlayed: [WSEPlayHistoryRecord]
    public var playbackPreferences: WSEPlaybackPreferences
    public var libraryPreferences: [String: String]

    public init(
        revision: Int64 = 0,
        generatedAt: Date = Date(),
        songs: [WSESongRecord] = [],
        playlists: [WSEPlaylistRecord] = [],
        folders: [WSEPlaylistFolderRecord] = [],
        favoriteSongIDs: [String] = [],
        savedAlbums: [String] = [],
        savedArtists: [String] = [],
        recentlyPlayed: [WSEPlayHistoryRecord] = [],
        playbackPreferences: WSEPlaybackPreferences = WSEPlaybackPreferences(),
        libraryPreferences: [String: String] = [:]
    ) {
        self.revision = revision
        self.generatedAt = generatedAt
        self.songs = songs
        self.playlists = playlists
        self.folders = folders
        self.favoriteSongIDs = favoriteSongIDs
        self.savedAlbums = savedAlbums
        self.savedArtists = savedArtists
        self.recentlyPlayed = recentlyPlayed
        self.playbackPreferences = playbackPreferences
        self.libraryPreferences = libraryPreferences
    }

    public var recordCounts: WSERecordCounts {
        WSERecordCounts(
            songs: songs.count,
            playlists: playlists.count,
            folders: folders.count,
            favorites: favoriteSongIDs.count,
            albums: savedAlbums.count,
            artists: savedArtists.count,
            history: recentlyPlayed.count
        )
    }

    public func song(id: String) -> WSESongRecord? {
        songs.first { $0.id == id }
    }

    /// Deterministic order and unique ids. Applied before a snapshot is built
    /// and after one is decoded so both devices agree.
    public func normalized() -> WSESongLibrarySnapshot {
        var copy = self
        var seenSongs = Set<String>()
        copy.songs = songs
            .filter { seenSongs.insert($0.id).inserted }
            .sorted { $0.id < $1.id }
        var seenPlaylists = Set<String>()
        copy.playlists = playlists
            .filter { seenPlaylists.insert($0.id).inserted }
            .map { playlist in
                var cleaned = playlist
                var seen = Set<String>()
                cleaned.songIDs = playlist.songIDs.filter { seen.insert($0).inserted }
                return cleaned
            }
            .sorted { $0.id < $1.id }
        copy.folders = folders.sorted { $0.id < $1.id }
        var seenFavorites = Set<String>()
        copy.favoriteSongIDs = favoriteSongIDs.filter { seenFavorites.insert($0).inserted }.sorted()
        copy.savedAlbums = Array(Set(savedAlbums)).sorted()
        copy.savedArtists = Array(Set(savedArtists)).sorted()
        copy.recentlyPlayed = recentlyPlayed
            .filter { seenSongs.contains($0.songID) }
            .sorted { lhs, rhs in
                if lhs.playedAt != rhs.playedAt { return lhs.playedAt > rhs.playedAt }
                return lhs.id < rhs.id
            }
        return copy
    }
}

public struct WSERecordCounts: Codable, Sendable, Equatable {
    public var songs: Int
    public var playlists: Int
    public var folders: Int
    public var favorites: Int
    public var albums: Int
    public var artists: Int
    public var history: Int

    public init(songs: Int = 0, playlists: Int = 0, folders: Int = 0, favorites: Int = 0, albums: Int = 0, artists: Int = 0, history: Int = 0) {
        self.songs = songs
        self.playlists = playlists
        self.folders = folders
        self.favorites = favorites
        self.albums = albums
        self.artists = artists
        self.history = history
    }
}

// MARK: - Snapshots

public struct WSESnapshotManifest: Codable, Sendable, Equatable {
    public var snapshotID: String
    public var protocolVersion: Int
    public var schemaVersion: Int
    public var accountScope: String
    public var sourceDeviceID: String
    public var destinationDeviceID: String
    public var createdAt: Date
    public var baseRevision: Int64
    public var recordCounts: WSERecordCounts
    public var compressedSize: Int64
    public var uncompressedSize: Int64
    public var checksum: String
    public var compression: WSECompressionAlgorithm
    public var segmentCount: Int
    public var segmentIndex: Int
    public var segmentOffset: Int64
    public var segmentLength: Int64
    public var segmentChecksum: String
    public var capabilities: [String]

    public init(
        snapshotID: String = UUID().uuidString,
        protocolVersion: Int = WSEConstants.protocolVersion,
        schemaVersion: Int = WSEConstants.schemaVersion,
        accountScope: String,
        sourceDeviceID: String,
        destinationDeviceID: String,
        createdAt: Date = Date(),
        baseRevision: Int64,
        recordCounts: WSERecordCounts,
        compressedSize: Int64,
        uncompressedSize: Int64,
        checksum: String,
        compression: WSECompressionAlgorithm,
        segmentCount: Int = 1,
        segmentIndex: Int = 0,
        segmentOffset: Int64 = 0,
        segmentLength: Int64? = nil,
        segmentChecksum: String? = nil,
        capabilities: [String] = []
    ) {
        self.snapshotID = snapshotID
        self.protocolVersion = protocolVersion
        self.schemaVersion = schemaVersion
        self.accountScope = accountScope
        self.sourceDeviceID = sourceDeviceID
        self.destinationDeviceID = destinationDeviceID
        self.createdAt = createdAt
        self.baseRevision = baseRevision
        self.recordCounts = recordCounts
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
        self.checksum = checksum
        self.compression = compression
        self.segmentCount = segmentCount
        self.segmentIndex = segmentIndex
        self.segmentOffset = segmentOffset
        self.segmentLength = segmentLength ?? compressedSize
        self.segmentChecksum = segmentChecksum ?? checksum
        self.capabilities = capabilities
    }
}

public struct WSESnapshotSegment: Sendable {
    public var index: Int
    public var data: Data
    public var manifest: WSESnapshotManifest

    public init(index: Int, data: Data, manifest: WSESnapshotManifest) {
        self.index = index
        self.data = data
        self.manifest = manifest
    }
}

public struct WSESnapshotBundle: Sendable {
    public var manifest: WSESnapshotManifest
    public var compressedData: Data
    public var segments: [WSESnapshotSegment]

    public init(manifest: WSESnapshotManifest, compressedData: Data, segments: [WSESnapshotSegment]) {
        self.manifest = manifest
        self.compressedData = compressedData
        self.segments = segments
    }
}

// MARK: - Changes and mutations

public enum WSEChangeKind: String, Codable, Sendable, CaseIterable {
    case songAdded
    case songUpdated
    case songRemoved
    case playlistCreated
    case playlistUpdated
    case playlistDeleted
    case playlistRenamed
    case playlistReordered
    case songAddedToPlaylist
    case songRemovedFromPlaylist
    case favoriteAdded
    case favoriteRemoved
    case albumSaved
    case albumRemoved
    case artistSaved
    case artistRemoved
    case preferenceChanged
    case historyUpdated
}

public enum WSEEntityType: String, Codable, Sendable {
    case song
    case playlist
    case favorite
    case album
    case artist
    case preference
    case history
}

/// Payload fields used by the change kinds. Nil fields are left out.
public struct WSEChangePayload: Codable, Sendable, Equatable {
    public var song: WSESongRecord?
    public var playlist: WSEPlaylistRecord?
    public var songID: String?
    public var playlistID: String?
    public var name: String?
    public var position: Int?
    public var songIDs: [String]?
    public var album: String?
    public var artist: String?
    public var preferenceKey: String?
    public var preferenceValue: String?
    public var history: [WSEPlayHistoryRecord]?

    public init(
        song: WSESongRecord? = nil,
        playlist: WSEPlaylistRecord? = nil,
        songID: String? = nil,
        playlistID: String? = nil,
        name: String? = nil,
        position: Int? = nil,
        songIDs: [String]? = nil,
        album: String? = nil,
        artist: String? = nil,
        preferenceKey: String? = nil,
        preferenceValue: String? = nil,
        history: [WSEPlayHistoryRecord]? = nil
    ) {
        self.song = song
        self.playlist = playlist
        self.songID = songID
        self.playlistID = playlistID
        self.name = name
        self.position = position
        self.songIDs = songIDs
        self.album = album
        self.artist = artist
        self.preferenceKey = preferenceKey
        self.preferenceValue = preferenceValue
        self.history = history
    }
}

/// One persistent change record. The same shape is used for local journal
/// entries and mutation submissions.
public struct WSEChangeRecord: Codable, Sendable, Equatable, Identifiable {
    public var mutationID: String
    public var entityID: String
    public var entityType: WSEEntityType
    public var kind: WSEChangeKind
    public var sourceDeviceID: String
    public var accountScope: String
    public var baseRevision: Int64
    /// Authoritative revision assigned by the iPhone. Zero until assigned.
    public var revision: Int64
    /// Logical clock used instead of trusting wall clocks alone.
    public var logicalClock: Int64
    public var timestamp: Date
    public var schemaVersion: Int
    public var payload: WSEChangePayload

    public var id: String { mutationID }

    public init(
        mutationID: String = UUID().uuidString,
        entityID: String,
        entityType: WSEEntityType,
        kind: WSEChangeKind,
        sourceDeviceID: String,
        accountScope: String,
        baseRevision: Int64,
        revision: Int64 = 0,
        logicalClock: Int64 = 0,
        timestamp: Date = Date(),
        schemaVersion: Int = WSEConstants.schemaVersion,
        payload: WSEChangePayload = WSEChangePayload()
    ) {
        self.mutationID = mutationID
        self.entityID = entityID
        self.entityType = entityType
        self.kind = kind
        self.sourceDeviceID = sourceDeviceID
        self.accountScope = accountScope
        self.baseRevision = baseRevision
        self.revision = revision
        self.logicalClock = logicalClock
        self.timestamp = timestamp
        self.schemaVersion = schemaVersion
        self.payload = payload
    }
}

public struct WSELibraryDelta: Codable, Sendable, Equatable {
    public var batchID: String
    public var baseRevision: Int64
    public var targetRevision: Int64
    public var changes: [WSEChangeRecord]
    public var requiresSnapshot: Bool

    public init(
        batchID: String = UUID().uuidString,
        baseRevision: Int64,
        targetRevision: Int64,
        changes: [WSEChangeRecord] = [],
        requiresSnapshot: Bool = false
    ) {
        self.batchID = batchID
        self.baseRevision = baseRevision
        self.targetRevision = targetRevision
        self.changes = changes
        self.requiresSnapshot = requiresSnapshot
    }
}

public struct WSEMutationBatch: Codable, Sendable, Equatable {
    public var batchID: String
    public var baseRevision: Int64
    public var mutations: [WSEChangeRecord]

    public init(batchID: String = UUID().uuidString, baseRevision: Int64, mutations: [WSEChangeRecord]) {
        self.batchID = batchID
        self.baseRevision = baseRevision
        self.mutations = mutations
    }
}

public struct WSEMutationAck: Codable, Sendable, Equatable {
    public var batchID: String
    public var acceptedIDs: [String]
    public var rejected: [WSEMutationRejection]
    public var authoritativeRevision: Int64
    public var delta: WSELibraryDelta?

    public init(
        batchID: String,
        acceptedIDs: [String],
        rejected: [WSEMutationRejection] = [],
        authoritativeRevision: Int64,
        delta: WSELibraryDelta? = nil
    ) {
        self.batchID = batchID
        self.acceptedIDs = acceptedIDs
        self.rejected = rejected
        self.authoritativeRevision = authoritativeRevision
        self.delta = delta
    }
}

// MARK: - Receipts and transfer queue

public enum WSETransferKind: String, Codable, Sendable {
    case snapshot
    case snapshotSegment
    case audio
    case artwork
    case lyrics
}

public enum WSETransferState: String, Codable, Sendable {
    case pending
    case queued
    case transferring
    case awaitingAck
    case complete
    case failed
    case cancelled
}

public enum WSEAckState: String, Codable, Sendable {
    case notRequired
    case pending
    case acknowledged
}

public struct WSETransferReceipt: Codable, Sendable, Equatable {
    public var receiptID: String
    public var transferID: String
    public var snapshotID: String?
    public var kind: WSETransferKind
    public var state: WSETransferState
    public var bytes: Int64
    public var checksum: String?
    public var importedRevision: Int64?
    public var importedSongCount: Int?
    public var importedPlaylistCount: Int?
    public var error: String?
    public var receivedAt: Date

    public init(
        receiptID: String = UUID().uuidString,
        transferID: String,
        snapshotID: String? = nil,
        kind: WSETransferKind,
        state: WSETransferState,
        bytes: Int64 = 0,
        checksum: String? = nil,
        importedRevision: Int64? = nil,
        importedSongCount: Int? = nil,
        importedPlaylistCount: Int? = nil,
        error: String? = nil,
        receivedAt: Date = Date()
    ) {
        self.receiptID = receiptID
        self.transferID = transferID
        self.snapshotID = snapshotID
        self.kind = kind
        self.state = state
        self.bytes = bytes
        self.checksum = checksum
        self.importedRevision = importedRevision
        self.importedSongCount = importedSongCount
        self.importedPlaylistCount = importedPlaylistCount
        self.error = error
        self.receivedAt = receivedAt
    }
}

public struct WSETransferTask: Codable, Sendable, Equatable, Identifiable {
    public var id: String { transferID }
    public var transferID: String
    public var transactionID: String
    public var snapshotID: String?
    public var kind: WSETransferKind
    public var state: WSETransferState
    public var attempts: Int
    public var lastKnownProgress: Double
    public var sourceFilePath: String?
    public var destinationDeviceID: String
    public var baseRevision: Int64
    public var targetRevision: Int64
    public var ackState: WSEAckState
    public var failure: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var nextAttemptAt: Date?
    public var sizeBytes: Int64
    public var checksum: String?
    public var itemID: String?
    public var metadata: [String: String]

    public init(
        transferID: String = UUID().uuidString,
        transactionID: String,
        snapshotID: String? = nil,
        kind: WSETransferKind,
        state: WSETransferState = .pending,
        attempts: Int = 0,
        lastKnownProgress: Double = 0,
        sourceFilePath: String? = nil,
        destinationDeviceID: String,
        baseRevision: Int64,
        targetRevision: Int64,
        ackState: WSEAckState = .notRequired,
        failure: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        nextAttemptAt: Date? = nil,
        sizeBytes: Int64 = 0,
        checksum: String? = nil,
        itemID: String? = nil,
        metadata: [String: String] = [:]
    ) {
        self.transferID = transferID
        self.transactionID = transactionID
        self.snapshotID = snapshotID
        self.kind = kind
        self.state = state
        self.attempts = attempts
        self.lastKnownProgress = lastKnownProgress
        self.sourceFilePath = sourceFilePath
        self.destinationDeviceID = destinationDeviceID
        self.baseRevision = baseRevision
        self.targetRevision = targetRevision
        self.ackState = ackState
        self.failure = failure
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.nextAttemptAt = nextAttemptAt
        self.sizeBytes = sizeBytes
        self.checksum = checksum
        self.itemID = itemID
        self.metadata = metadata
    }
}

// MARK: - Pairing payloads

public struct WSEPairingRequest: Codable, Sendable, Equatable {
    public var sessionID: String
    public var nonce: String
    public var initiatorDeviceID: String
    public var accountScope: String?
    public var expiresAt: Date
    public var device: WSEDeviceIdentity?
    public var capabilities: WSECapabilities?

    public init(
        sessionID: String,
        nonce: String,
        initiatorDeviceID: String,
        accountScope: String? = nil,
        expiresAt: Date,
        device: WSEDeviceIdentity? = nil,
        capabilities: WSECapabilities? = nil
    ) {
        self.sessionID = sessionID
        self.nonce = nonce
        self.initiatorDeviceID = initiatorDeviceID
        self.accountScope = accountScope
        self.expiresAt = expiresAt
        self.device = device
        self.capabilities = capabilities
    }
}

public struct WSEPairingChallenge: Codable, Sendable, Equatable {
    public var sessionID: String
    public var confirmationCode: String
    public var responderDeviceID: String
    public var expiresAt: Date
    public var device: WSEDeviceIdentity?
    public var capabilities: WSECapabilities?

    public init(
        sessionID: String,
        confirmationCode: String,
        responderDeviceID: String,
        expiresAt: Date,
        device: WSEDeviceIdentity? = nil,
        capabilities: WSECapabilities? = nil
    ) {
        self.sessionID = sessionID
        self.confirmationCode = confirmationCode
        self.responderDeviceID = responderDeviceID
        self.expiresAt = expiresAt
        self.device = device
        self.capabilities = capabilities
    }
}

public struct WSEPairingConfirmation: Codable, Sendable, Equatable {
    public var sessionID: String
    public var code: String
    public var deviceID: String
    public var accepted: Bool
    public var device: WSEDeviceIdentity?
    public var capabilities: WSECapabilities?
    public var decidedAt: Date

    public init(
        sessionID: String,
        code: String,
        deviceID: String,
        accepted: Bool,
        device: WSEDeviceIdentity? = nil,
        capabilities: WSECapabilities? = nil,
        decidedAt: Date = Date()
    ) {
        self.sessionID = sessionID
        self.code = code
        self.deviceID = deviceID
        self.accepted = accepted
        self.device = device
        self.capabilities = capabilities
        self.decidedAt = decidedAt
    }
}

public struct WSEPairingApproval: Codable, Sendable, Equatable {
    public var sessionID: String
    public var secretBase64: String
    public var accountScope: String
    public var responderDeviceID: String
    public var device: WSEDeviceIdentity?
    public var negotiated: WSECapabilities?
    public var grantID: String?

    public init(
        sessionID: String,
        secretBase64: String,
        accountScope: String,
        responderDeviceID: String,
        device: WSEDeviceIdentity? = nil,
        negotiated: WSECapabilities? = nil,
        grantID: String? = nil
    ) {
        self.sessionID = sessionID
        self.secretBase64 = secretBase64
        self.accountScope = accountScope
        self.responderDeviceID = responderDeviceID
        self.device = device
        self.negotiated = negotiated
        self.grantID = grantID
    }
}

/// Persistent application-level relationship. The secret is stored in the
/// Keychain; this value carries the non-secret record.
public struct WSEPairingCredential: Codable, Sendable, Equatable {
    public var peerDeviceID: String
    public var peerDevice: WSEDeviceIdentity?
    public var accountScope: String
    public var pairedAt: Date
    public var negotiated: WSECapabilities
    public var grantID: String?

    public init(
        peerDeviceID: String,
        peerDevice: WSEDeviceIdentity? = nil,
        accountScope: String,
        pairedAt: Date = Date(),
        negotiated: WSECapabilities = WSECapabilities(),
        grantID: String? = nil
    ) {
        self.peerDeviceID = peerDeviceID
        self.peerDevice = peerDevice
        self.accountScope = accountScope
        self.pairedAt = pairedAt
        self.negotiated = negotiated
        self.grantID = grantID
    }
}

public struct WSEDeviceState: Codable, Sendable, Equatable {
    public var installationID: String
    public var libraryRevision: Int64
    public var watchRevision: Int64
    public var syncState: WSESyncState
    public var pendingMutationCount: Int
    public var importedSongCount: Int
    public var importedPlaylistCount: Int
    public var availableStorageBytes: Int64
    public var lastSyncAt: Date?
    public var lastError: String?
    public var reportedAt: Date

    public init(
        installationID: String,
        libraryRevision: Int64 = 0,
        watchRevision: Int64 = 0,
        syncState: WSESyncState = .unpaired,
        pendingMutationCount: Int = 0,
        importedSongCount: Int = 0,
        importedPlaylistCount: Int = 0,
        availableStorageBytes: Int64 = 0,
        lastSyncAt: Date? = nil,
        lastError: String? = nil,
        reportedAt: Date = Date()
    ) {
        self.installationID = installationID
        self.libraryRevision = libraryRevision
        self.watchRevision = watchRevision
        self.syncState = syncState
        self.pendingMutationCount = pendingMutationCount
        self.importedSongCount = importedSongCount
        self.importedPlaylistCount = importedPlaylistCount
        self.availableStorageBytes = availableStorageBytes
        self.lastSyncAt = lastSyncAt
        self.lastError = lastError
        self.reportedAt = reportedAt
    }
}

/// One small slice of a large library snapshot. Page 0 carries the full
/// metadata (playlists, folders, favourites, preferences) plus the first
/// songs; later pages append songs only. The watch acknowledges every page so
/// the phone sends pages one at a time and yields to stream requests.
public struct WSELibraryPage: Codable, Sendable, Equatable {
    public var syncID: String
    public var revision: Int64
    public var pageIndex: Int
    public var pageCount: Int
    public var pageSize: Int
    public var totalSongCount: Int
    public var songs: [WSESongRecord]
    public var metadata: WSESongLibrarySnapshot?

    public init(
        syncID: String,
        revision: Int64,
        pageIndex: Int,
        pageCount: Int,
        pageSize: Int,
        totalSongCount: Int,
        songs: [WSESongRecord],
        metadata: WSESongLibrarySnapshot? = nil
    ) {
        self.syncID = syncID
        self.revision = revision
        self.pageIndex = pageIndex
        self.pageCount = pageCount
        self.pageSize = pageSize
        self.totalSongCount = totalSongCount
        self.songs = songs
        self.metadata = metadata
    }
}

public struct WSELibraryPageAck: Codable, Sendable, Equatable {
    public var syncID: String
    public var revision: Int64
    public var pageIndex: Int
    public var receivedSongCount: Int
    public var complete: Bool
    public var error: String?

    public init(
        syncID: String,
        revision: Int64,
        pageIndex: Int,
        receivedSongCount: Int,
        complete: Bool,
        error: String? = nil
    ) {
        self.syncID = syncID
        self.revision = revision
        self.pageIndex = pageIndex
        self.receivedSongCount = receivedSongCount
        self.complete = complete
        self.error = error
    }
}

/// Shared paging rules for the phone and the watch.
public enum WSEPagedSync {
    /// Small enough for one durable WatchConnectivity message, large enough
    /// that a normal library syncs in a few pages.
    public static let pageSize = 40

    /// Splits songs into deterministic pages. Preferred IDs (recent, favourite
    /// and local/offline songs) go into page 0 so they are playable at once.
    public static func pages(
        for snapshot: WSESongLibrarySnapshot,
        pageSize: Int = WSEPagedSync.pageSize,
        preferredSongIDs: [String] = []
    ) -> [[WSESongRecord]] {
        let size = max(1, pageSize)
        var byID: [String: WSESongRecord] = [:]
        byID.reserveCapacity(snapshot.songs.count)
        for song in snapshot.songs where byID[song.id] == nil {
            byID[song.id] = song
        }
        var ordered: [WSESongRecord] = []
        ordered.reserveCapacity(byID.count)
        var seen = Set<String>()
        seen.reserveCapacity(byID.count)
        for id in preferredSongIDs {
            if seen.insert(id).inserted, let song = byID[id] {
                ordered.append(song)
            }
        }
        for song in snapshot.songs where seen.insert(song.id).inserted {
            ordered.append(song)
        }
        guard !ordered.isEmpty else { return [] }
        var chunks: [[WSESongRecord]] = []
        chunks.reserveCapacity((ordered.count + size - 1) / size)
        var start = 0
        while start < ordered.count {
            let end = min(start + size, ordered.count)
            chunks.append(Array(ordered[start..<end]))
            start = end
        }
        return chunks
    }

    /// Snapshot metadata without songs, used for page 0.
    public static func metadataSnapshot(from snapshot: WSESongLibrarySnapshot) -> WSESongLibrarySnapshot {
        var metadata = snapshot
        metadata.songs = []
        return metadata
    }
}
