import Foundation

// MARK: - Shared identity

public enum LCWIdentity {
    /// Keychain / UserDefaults suffixes. Bundle identifiers stay with the
    /// existing `com.opentune.*` values so update continuity is preserved.
    public static let watchBundleIdentifier = "com.opentune.ios.watch"
    public static let companionBundleIdentifier = "com.opentune.ios"
    public static let appGroupIdentifier = "group.com.opentune.ios"
    public static let installationIDDefaultsKey = "lcw.watch.installationID"
    public static let pairingStateDefaultsKey = "lcw.watch.pairingState"
    public static let accountScopeDefaultsKey = "lcw.watch.accountScope"
    public static let keychainService = "com.opentune.ios.watch"
    public static let keychainPairingSecretAccount = "lcw.pairing.secret"
    public static let keychainAuthorizationAccount = "lcw.authorization.credential"
    public static let applicationContextKey = "lcw.state"
    public static let userInfoKindKey = "lcw.kind"
}

// MARK: - Device and capabilities

public struct LCWDeviceInfo: Codable, Sendable, Equatable {
    public var installationID: String
    public var deviceName: String
    public var modelIdentifier: String?
    public var systemVersion: String
    public var appVersion: String
    public var buildNumber: String
    public var isCellular: Bool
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
        isCellular: Bool = false,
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
        self.isCellular = isCellular
        self.pairedAt = pairedAt
        self.lastSeenAt = lastSeenAt
        self.lastSyncAt = lastSyncAt
    }

    /// "Apple Watch SE (2nd generation), watchOS 9.4" — only values the running
    /// app can read; unknown parts are left out instead of invented.
    public var displayDescription: String {
        let parts = [deviceName, "watchOS \(systemVersion)"]
        return parts.joined(separator: ", ")
    }
}

public struct LCWCapabilities: Codable, Sendable, Equatable {
    public var supportsCompanionPlayback: Bool
    public var supportsIndependentPlayback: Bool
    public var supportsStreaming: Bool
    public var supportsOfflinePlayback: Bool
    public var supportsLyrics: Bool
    public var supportsDJ: Bool
    public var supportsSmartShuffle: Bool
    public var supportsRadio: Bool
    public var supportsComplications: Bool
    public var supportsCrownVolume: Bool
    public var availableStorageBytes: Int64
    public var audioRouteKinds: [String]

    public init(
        supportsCompanionPlayback: Bool = true,
        supportsIndependentPlayback: Bool = false,
        supportsStreaming: Bool = false,
        supportsOfflinePlayback: Bool = true,
        supportsLyrics: Bool = true,
        supportsDJ: Bool = true,
        supportsSmartShuffle: Bool = true,
        supportsRadio: Bool = false,
        supportsComplications: Bool = false,
        supportsCrownVolume: Bool = false,
        availableStorageBytes: Int64 = 0,
        audioRouteKinds: [String] = []
    ) {
        self.supportsCompanionPlayback = supportsCompanionPlayback
        self.supportsIndependentPlayback = supportsIndependentPlayback
        self.supportsStreaming = supportsStreaming
        self.supportsOfflinePlayback = supportsOfflinePlayback
        self.supportsLyrics = supportsLyrics
        self.supportsDJ = supportsDJ
        self.supportsSmartShuffle = supportsSmartShuffle
        self.supportsRadio = supportsRadio
        self.supportsComplications = supportsComplications
        self.supportsCrownVolume = supportsCrownVolume
        self.availableStorageBytes = availableStorageBytes
        self.audioRouteKinds = audioRouteKinds
    }
}

public struct LCWStorageReport: Codable, Sendable, Equatable {
    public var availableBytes: Int64
    public var audioBytes: Int64
    public var artworkBytes: Int64
    public var metadataBytes: Int64
    public var limitBytes: Int64
    public var reportedAt: Date

    public init(
        availableBytes: Int64,
        audioBytes: Int64,
        artworkBytes: Int64,
        metadataBytes: Int64,
        limitBytes: Int64,
        reportedAt: Date = Date()
    ) {
        self.availableBytes = availableBytes
        self.audioBytes = audioBytes
        self.artworkBytes = artworkBytes
        self.metadataBytes = metadataBytes
        self.limitBytes = limitBytes
        self.reportedAt = reportedAt
    }

    public var listenifyBytes: Int64 { audioBytes + artworkBytes + metadataBytes }
}

public enum LCWConnectionState: String, Codable, Sendable {
    case unknown
    case unsupported
    case notActivated
    case activatedNoWatch
    case watchNotInstalled
    case unreachable
    case reachable
    case paired
}

public enum LCWPlaybackMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case companion
    case independent
    case automatic

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .companion: return "Companion Playback"
        case .independent: return "Independent Playback"
        case .automatic: return "Automatic"
        }
    }
}

public enum LCWRepeatMode: String, Codable, Sendable, CaseIterable {
    case off
    case one
    case all
}

// MARK: - Playback

public struct LCWTrackSnapshot: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String
    public var duration: Double
    public var artworkID: String?
    public var providerID: String
    public var isExplicit: Bool
    public var isLocal: Bool
    public var isAvailableOffline: Bool

    public init(
        id: String,
        title: String,
        artist: String,
        album: String,
        duration: Double,
        artworkID: String? = nil,
        providerID: String = "listenify",
        isExplicit: Bool = false,
        isLocal: Bool = false,
        isAvailableOffline: Bool = false
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artworkID = artworkID
        self.providerID = providerID
        self.isExplicit = isExplicit
        self.isLocal = isLocal
        self.isAvailableOffline = isAvailableOffline
    }
}

/// Timestamped authoritative playback state. The watch interpolates locally
/// from `position` + `timestamp` and never asks for a position every second.
public struct LCWPlaybackSnapshot: Codable, Sendable, Equatable {
    public var track: LCWTrackSnapshot?
    public var isPlaying: Bool
    public var position: Double
    public var rate: Double
    public var timestamp: Date
    public var shuffleEnabled: Bool
    public var repeatMode: LCWRepeatMode
    public var playbackRevision: Int64
    public var queueRevision: Int64
    public var sourceDeviceName: String
    public var sourceDeviceKind: String
    public var playbackMode: LCWPlaybackMode
    public var isLiked: Bool
    public var volume: Double?
    public var djEnabled: Bool
    public var smartShuffleEnabled: Bool

    public init(
        track: LCWTrackSnapshot? = nil,
        isPlaying: Bool = false,
        position: Double = 0,
        rate: Double = 1,
        timestamp: Date = Date(),
        shuffleEnabled: Bool = false,
        repeatMode: LCWRepeatMode = .off,
        playbackRevision: Int64 = 0,
        queueRevision: Int64 = 0,
        sourceDeviceName: String,
        sourceDeviceKind: String = "iPhone",
        playbackMode: LCWPlaybackMode = .companion,
        isLiked: Bool = false,
        volume: Double? = nil,
        djEnabled: Bool = false,
        smartShuffleEnabled: Bool = false
    ) {
        self.track = track
        self.isPlaying = isPlaying
        self.position = position
        self.rate = rate
        self.timestamp = timestamp
        self.shuffleEnabled = shuffleEnabled
        self.repeatMode = repeatMode
        self.playbackRevision = playbackRevision
        self.queueRevision = queueRevision
        self.sourceDeviceName = sourceDeviceName
        self.sourceDeviceKind = sourceDeviceKind
        self.playbackMode = playbackMode
        self.isLiked = isLiked
        self.volume = volume
        self.djEnabled = djEnabled
        self.smartShuffleEnabled = smartShuffleEnabled
    }

    /// Playhead at `date`, interpolated from the authoritative snapshot.
    public func interpolatedPosition(at date: Date = Date()) -> Double {
        guard isPlaying, let track else { return position }
        let elapsed = max(0, date.timeIntervalSince(timestamp)) * max(0, rate)
        return min(track.duration > 0 ? track.duration : position + elapsed, position + elapsed)
    }

    public var isEmpty: Bool { track == nil }
}

public struct LCWQueueSnapshot: Codable, Sendable, Equatable {
    public var revision: Int64
    public var currentTrackID: String?
    public var upcoming: [LCWTrackSnapshot]
    public var history: [LCWTrackSnapshot]
    public var shuffleEnabled: Bool
    public var djSelections: [String]

    public init(
        revision: Int64,
        currentTrackID: String? = nil,
        upcoming: [LCWTrackSnapshot] = [],
        history: [LCWTrackSnapshot] = [],
        shuffleEnabled: Bool = false,
        djSelections: [String] = []
    ) {
        self.revision = revision
        self.currentTrackID = currentTrackID
        self.upcoming = upcoming
        self.history = history
        self.shuffleEnabled = shuffleEnabled
        self.djSelections = djSelections
    }
}

public enum LCWPlaybackCommand: Codable, Sendable, Equatable {
    case play
    case pause
    case toggle
    case next
    case previous
    case seek(Double)
    case setShuffle(Bool)
    case setRepeat(LCWRepeatMode)
    case playSong(id: String)
    case playPlaylist(id: String)
    case playAlbum(id: String)
    case playArtist(id: String)
    case setLiked(Bool)
    case setDJ(Bool)
    case setSmartShuffle(Bool)
    case setVolume(Double)
    case enableRadioStation(id: String)

    public var isTimeSensitive: Bool {
        switch self {
        case .play, .pause, .toggle, .next, .previous, .seek:
            return true
        default:
            return false
        }
    }
}

/// The watch asks the paired iPhone for a playable stream URL so it can stream
/// a library song without downloading it first.
public struct LCWStreamRequest: Codable, Sendable, Equatable {
    public var requestID: String
    public var songID: String

    public init(requestID: String = UUID().uuidString, songID: String) {
        self.requestID = requestID
        self.songID = songID
    }
}

public struct LCWStreamResponse: Codable, Sendable, Equatable {
    public var requestID: String
    public var songID: String
    public var url: String?
    public var headers: [String: String]
    public var error: String?

    public init(
        requestID: String,
        songID: String,
        url: String? = nil,
        headers: [String: String] = [:],
        error: String? = nil
    ) {
        self.requestID = requestID
        self.songID = songID
        self.url = url
        self.headers = headers
        self.error = error
    }
}

public enum LCWPlaybackTransferDirection: String, Codable, Sendable {
    case toWatch
    case toPhone
}

/// Moves the current song between the iPhone and the paired Apple Watch.
public struct LCWPlaybackTransfer: Codable, Sendable, Equatable {
    public var track: LCWTrackSnapshot
    public var position: Double
    public var direction: LCWPlaybackTransferDirection

    public init(track: LCWTrackSnapshot, position: Double = 0, direction: LCWPlaybackTransferDirection) {
        self.track = track
        self.position = position
        self.direction = direction
    }
}

public struct LCWPlaybackCommandEnvelopeBody: Codable, Sendable, Equatable {
    public var command: LCWPlaybackCommand
    public var issuedAt: Date
    public var basePlaybackRevision: Int64

    public init(command: LCWPlaybackCommand, issuedAt: Date = Date(), basePlaybackRevision: Int64) {
        self.command = command
        self.issuedAt = issuedAt
        self.basePlaybackRevision = basePlaybackRevision
    }

    /// A command that sat in a queue during a long disconnection must not run.
    public func validate(now: Date = Date(), maximumAge: TimeInterval = LCWProtocol.interactiveCommandLifetime) throws {
        guard command.isTimeSensitive else { return }
        guard now.timeIntervalSince(issuedAt) <= maximumAge else {
            throw LCWValidationError.expired
        }
    }
}

public enum LCWQueueCommand: Codable, Sendable, Equatable {
    case playQueued(id: String)
    case remove(id: String)
    case move(from: Int, to: Int)
    case clear
    case refresh
}

public struct LCWQueueCommandBody: Codable, Sendable, Equatable {
    public var command: LCWQueueCommand
    public var baseQueueRevision: Int64
    public var issuedAt: Date

    public init(command: LCWQueueCommand, baseQueueRevision: Int64, issuedAt: Date = Date()) {
        self.command = command
        self.baseQueueRevision = baseQueueRevision
        self.issuedAt = issuedAt
    }
}

// MARK: - Lyrics

public struct LCWLyricLine: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var text: String
    public var translatedText: String?
    public var start: Double
    public var end: Double

    public init(id: String = UUID().uuidString, text: String, translatedText: String? = nil, start: Double, end: Double) {
        self.id = id
        self.text = text
        self.translatedText = translatedText
        self.start = start
        self.end = end
    }
}

public struct LCWLyricsSnapshot: Codable, Sendable, Equatable {
    public var trackID: String
    public var lines: [LCWLyricLine]
    public var isSynchronized: Bool
    public var source: String

    public init(trackID: String, lines: [LCWLyricLine], isSynchronized: Bool, source: String) {
        self.trackID = trackID
        self.lines = lines
        self.isSynchronized = isSynchronized
        self.source = source
    }

    public func lineIndex(at position: Double) -> Int? {
        guard isSynchronized, !lines.isEmpty else { return nil }
        var result: Int?
        for (index, line) in lines.enumerated() where line.start <= position {
            result = index
        }
        return result
    }
}

// MARK: - Library and synchronization content

public struct LCWLibraryTrack: Codable, Sendable, Hashable, Identifiable {
    public var track: LCWTrackSnapshot
    public var playlists: [String]
    public var favorite: Bool
    public var addedAt: Date?
    public var playCount: Int
    public var lastPlayedAt: Date?

    public var id: String { track.id }

    public init(
        track: LCWTrackSnapshot,
        playlists: [String] = [],
        favorite: Bool = false,
        addedAt: Date? = nil,
        playCount: Int = 0,
        lastPlayedAt: Date? = nil
    ) {
        self.track = track
        self.playlists = playlists
        self.favorite = favorite
        self.addedAt = addedAt
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
    }
}

public struct LCWPlaylistSummary: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var trackCount: Int
    public var artworkID: String?
    public var updatedAt: Date?

    public init(id: String, name: String, trackCount: Int, artworkID: String? = nil, updatedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.trackCount = trackCount
        self.artworkID = artworkID
        self.updatedAt = updatedAt
    }
}

public struct LCWLibrarySnapshot: Codable, Sendable, Equatable {
    public var revision: Int64
    public var generatedAt: Date
    public var tracks: [LCWLibraryTrack]
    public var playlists: [LCWPlaylistSummary]

    public init(revision: Int64, generatedAt: Date = Date(), tracks: [LCWLibraryTrack], playlists: [LCWPlaylistSummary]) {
        self.revision = revision
        self.generatedAt = generatedAt
        self.tracks = tracks
        self.playlists = playlists
    }
}

/// One part of the library. A big library travels as several small parts so
/// the first songs arrive at once and each message stays quick to send.
public struct LCWLibraryChunk: Codable, Sendable, Equatable {
    public var revision: Int64
    /// Zero-based part number.
    public var index: Int
    /// How many parts this library takes in total.
    public var count: Int
    public var tracks: [LCWLibraryTrack]
    /// Sent once, with part zero.
    public var playlists: [LCWPlaylistSummary]
    public var generatedAt: Date

    public init(
        revision: Int64,
        index: Int,
        count: Int,
        tracks: [LCWLibraryTrack],
        playlists: [LCWPlaylistSummary] = [],
        generatedAt: Date = Date()
    ) {
        self.revision = revision
        self.index = index
        self.count = count
        self.tracks = tracks
        self.playlists = playlists
        self.generatedAt = generatedAt
    }
}

public enum LCWAssetKind: String, Codable, Sendable, CaseIterable {
    case audio
    case artwork
    case lyrics
    case metadata
    case playlist
}

public enum LCWTransferEligibility: String, Codable, Sendable, CaseIterable {
    case offline
    case metadataOnly
    case requiresCompanion
    case requiresInternet
    case notEligible

    public var label: String {
        switch self {
        case .offline: return "Available offline"
        case .metadataOnly: return "Metadata only"
        case .requiresCompanion: return "Requires iPhone"
        case .requiresInternet: return "Requires internet"
        case .notEligible: return "Not eligible for transfer"
        }
    }
}

public enum LCWTransferState: String, Codable, Sendable, CaseIterable {
    case pending
    case queued
    case transferring
    case verifying
    case complete
    case failed
    case cancelled
    case unsupported
}

public struct LCWManifestEntry: Codable, Sendable, Hashable, Identifiable {
    public var contentID: String
    public var providerID: String
    public var kind: LCWAssetKind
    public var contentRevision: String
    public var expectedByteSize: Int64
    public var checksum: String?
    public var eligibility: LCWTransferEligibility
    public var dependencies: [String]
    public var priority: Int
    public var state: LCWTransferState
    public var trackID: String?

    public var id: String { "\(kind.rawValue):\(contentID)" }

    public init(
        contentID: String,
        providerID: String,
        kind: LCWAssetKind,
        contentRevision: String,
        expectedByteSize: Int64,
        checksum: String? = nil,
        eligibility: LCWTransferEligibility,
        dependencies: [String] = [],
        priority: Int = 50,
        state: LCWTransferState = .pending,
        trackID: String? = nil
    ) {
        self.contentID = contentID
        self.providerID = providerID
        self.kind = kind
        self.contentRevision = contentRevision
        self.expectedByteSize = expectedByteSize
        self.checksum = checksum
        self.eligibility = eligibility
        self.dependencies = dependencies
        self.priority = priority
        self.state = state
        self.trackID = trackID
    }
}

public struct LCWSyncManifest: Codable, Sendable, Equatable {
    public var revision: Int64
    public var generatedAt: Date
    public var entries: [LCWManifestEntry]

    public init(revision: Int64, generatedAt: Date = Date(), entries: [LCWManifestEntry]) {
        self.revision = revision
        self.generatedAt = generatedAt
        self.entries = entries
    }

    public var totalBytes: Int64 {
        entries.filter { $0.state != .complete }.reduce(0) { $0 + max(0, $1.expectedByteSize) }
    }
}

// MARK: - Application-level pairing payloads

//
// Both apps send these exact shapes. They are kept in the shared module so the
// iPhone and the watch cannot drift apart: a field that one side writes is a
// field the other side reads.

/// The iPhone starts a session, or the watch asks the iPhone for one.
public struct LCWPairingRequest: Codable, Sendable, Equatable {
    public var sessionID: String
    public var nonce: String
    public var confirmationCode: String
    public var accountScope: String?
    public var expiresAt: Date
    public var initiatorInstallationID: String
    public var device: LCWDeviceInfo?
    public var capabilities: LCWCapabilities?

    public init(
        sessionID: String,
        nonce: String,
        confirmationCode: String,
        accountScope: String? = nil,
        expiresAt: Date,
        initiatorInstallationID: String,
        device: LCWDeviceInfo? = nil,
        capabilities: LCWCapabilities? = nil
    ) {
        self.sessionID = sessionID
        self.nonce = nonce
        self.confirmationCode = confirmationCode
        self.accountScope = accountScope
        self.expiresAt = expiresAt
        self.initiatorInstallationID = initiatorInstallationID
        self.device = device
        self.capabilities = capabilities
    }
}

/// The iPhone's answer: the code to show, plus the iPhone's identity.
public struct LCWPairingChallenge: Codable, Sendable, Equatable {
    public var sessionID: String
    public var confirmationCode: String
    public var responderInstallationID: String
    public var expiresAt: Date
    public var device: LCWDeviceInfo?
    public var capabilities: LCWCapabilities?

    public init(
        sessionID: String,
        confirmationCode: String,
        responderInstallationID: String,
        expiresAt: Date,
        device: LCWDeviceInfo? = nil,
        capabilities: LCWCapabilities? = nil
    ) {
        self.sessionID = sessionID
        self.confirmationCode = confirmationCode
        self.responderInstallationID = responderInstallationID
        self.expiresAt = expiresAt
        self.device = device
        self.capabilities = capabilities
    }
}

/// The watch's answer after the user checks the code.
public struct LCWPairingConfirmation: Codable, Sendable, Equatable {
    public var sessionID: String
    public var code: String
    public var installationID: String
    public var accepted: Bool
    public var device: LCWDeviceInfo?
    public var decidedAt: Date

    public init(
        sessionID: String,
        code: String,
        installationID: String,
        accepted: Bool,
        device: LCWDeviceInfo? = nil,
        decidedAt: Date = Date()
    ) {
        self.sessionID = sessionID
        self.code = code
        self.installationID = installationID
        self.accepted = accepted
        self.device = device
        self.decidedAt = decidedAt
    }
}

/// The iPhone's approval, carrying the shared pairing secret.
public struct LCWPairingApproval: Codable, Sendable, Equatable {
    public var sessionID: String
    public var secretBase64: String
    public var accountScope: String?
    public var device: LCWDeviceInfo?
    public var grantID: String?

    public init(
        sessionID: String,
        secretBase64: String,
        accountScope: String? = nil,
        device: LCWDeviceInfo? = nil,
        grantID: String? = nil
    ) {
        self.sessionID = sessionID
        self.secretBase64 = secretBase64
        self.accountScope = accountScope
        self.device = device
        self.grantID = grantID
    }
}

/// Settings and playback preferences, sent by the iPhone so both apps agree.
public struct LCWSettingsUpdate: Codable, Sendable, Equatable {
    public var preferences: LCWSyncPreferences
    public var playbackMode: LCWPlaybackMode
    public var updatedAt: Date

    public init(preferences: LCWSyncPreferences, playbackMode: LCWPlaybackMode, updatedAt: Date = Date()) {
        self.preferences = preferences
        self.playbackMode = playbackMode
        self.updatedAt = updatedAt
    }
}

/// What the watch reports about its own sync state. The iPhone reads this to
/// show real counts instead of an assumed progress.
public struct LCWStateSummary: Codable, Sendable, Equatable {
    public var phase: String
    public var manifestRevision: Int64
    public var completedCount: Int
    public var pendingCount: Int
    public var failedCount: Int
    public var verifiedBytes: Int64
    public var expectedBytes: Int64
    public var availableBytes: Int64
    public var lastError: String?
    public var existing: [LCWManifestEntry]

    public init(
        phase: String,
        manifestRevision: Int64,
        completedCount: Int,
        pendingCount: Int,
        failedCount: Int,
        verifiedBytes: Int64,
        expectedBytes: Int64,
        availableBytes: Int64,
        lastError: String? = nil,
        existing: [LCWManifestEntry] = []
    ) {
        self.phase = phase
        self.manifestRevision = manifestRevision
        self.completedCount = completedCount
        self.pendingCount = pendingCount
        self.failedCount = failedCount
        self.verifiedBytes = verifiedBytes
        self.expectedBytes = expectedBytes
        self.availableBytes = availableBytes
        self.lastError = lastError
        self.existing = existing
    }
}

// MARK: - Preferences

public struct LCWAutoSyncPreferences: Codable, Sendable, Equatable {
    public var syncFavorites: Bool
    public var syncSelectedPlaylists: Bool
    public var syncRecentlyPlayed: Bool
    public var syncFrequentlyPlayed: Bool
    public var syncNewMusicInPlaylists: Bool
    public var removeDeletedFromPlaylists: Bool
    public var syncArtwork: Bool
    public var syncLyrics: Bool
    public var refreshMetadata: Bool
    public var downloadNewEligibleMusic: Bool
    /// Optional so preferences saved by older builds still decode. True while
    /// Independent Playback is set to Download to Watch (full library).
    public var downloadFullLibrary: Bool?
    /// Optional so older preferences decode. Nil means on (true). The watch
    /// searches and resolves streams directly from the server.
    public var serverStream: Bool?
    /// Selected Listenify watch face preset (`<display>-<look>`), picked in
    /// the watch app or from Manage Watch on iPhone.
    public var watchFacePreset: String?
    /// Selected color look for the complication and watch app accent.
    public var watchFaceLook: String?
    public var preferWiFi: Bool
    public var preferCharging: Bool
    public var allowCellular: Bool
    public var automaticEnabled: Bool

    public init(
        syncFavorites: Bool = true,
        syncSelectedPlaylists: Bool = true,
        syncRecentlyPlayed: Bool = true,
        syncFrequentlyPlayed: Bool = false,
        syncNewMusicInPlaylists: Bool = true,
        removeDeletedFromPlaylists: Bool = true,
        syncArtwork: Bool = true,
        syncLyrics: Bool = true,
        refreshMetadata: Bool = true,
        downloadNewEligibleMusic: Bool = true,
        preferWiFi: Bool = true,
        preferCharging: Bool = true,
        allowCellular: Bool = false,
        automaticEnabled: Bool = true,
        downloadFullLibrary: Bool? = nil,
        serverStream: Bool? = nil,
        watchFacePreset: String? = nil,
        watchFaceLook: String? = nil
    ) {
        self.syncFavorites = syncFavorites
        self.syncSelectedPlaylists = syncSelectedPlaylists
        self.syncRecentlyPlayed = syncRecentlyPlayed
        self.syncFrequentlyPlayed = syncFrequentlyPlayed
        self.syncNewMusicInPlaylists = syncNewMusicInPlaylists
        self.removeDeletedFromPlaylists = removeDeletedFromPlaylists
        self.syncArtwork = syncArtwork
        self.syncLyrics = syncLyrics
        self.refreshMetadata = refreshMetadata
        self.downloadNewEligibleMusic = downloadNewEligibleMusic
        self.preferWiFi = preferWiFi
        self.preferCharging = preferCharging
        self.allowCellular = allowCellular
        self.automaticEnabled = automaticEnabled
        self.downloadFullLibrary = downloadFullLibrary
        self.serverStream = serverStream
        self.watchFacePreset = watchFacePreset
        self.watchFaceLook = watchFaceLook
    }
}

public struct LCWStoragePreferences: Codable, Sendable, Equatable {
    public var audioLimitBytes: Int64
    public var artworkLimitBytes: Int64
    public var automaticEviction: Bool
    public var removeOldDownloads: Bool

    public init(
        audioLimitBytes: Int64 = 4_000_000_000,
        artworkLimitBytes: Int64 = 150_000_000,
        automaticEviction: Bool = true,
        removeOldDownloads: Bool = false
    ) {
        self.audioLimitBytes = audioLimitBytes
        self.artworkLimitBytes = artworkLimitBytes
        self.automaticEviction = automaticEviction
        self.removeOldDownloads = removeOldDownloads
    }
}

public struct LCWSyncPreferences: Codable, Sendable, Equatable {
    public var automatic: LCWAutoSyncPreferences
    public var storage: LCWStoragePreferences
    public var playbackMode: LCWPlaybackMode
    public var syncedPlaylistIDs: [String]
    public var syncedTrackIDs: [String]

    /// Server Stream is on unless the user turns it off.
    public var serverStreamEnabled: Bool { automatic.serverStream ?? true }

    public init(
        automatic: LCWAutoSyncPreferences = LCWAutoSyncPreferences(),
        storage: LCWStoragePreferences = LCWStoragePreferences(),
        playbackMode: LCWPlaybackMode = .companion,
        syncedPlaylistIDs: [String] = [],
        syncedTrackIDs: [String] = []
    ) {
        self.automatic = automatic
        self.storage = storage
        self.playbackMode = playbackMode
        self.syncedPlaylistIDs = syncedPlaylistIDs
        self.syncedTrackIDs = syncedTrackIDs
    }
}

/// Storage arithmetic shared by the iPhone setup screens and the watch.
public enum LCWStorageMath {
    /// Keeps a safety margin so Listenify never fills the watch.
    public static func safetyMargin(forAvailableBytes available: Int64) -> Int64 {
        max(50_000_000, available / 10)
    }

    public static func usableBytes(available: Int64) -> Int64 {
        max(0, available - safetyMargin(forAvailableBytes: available))
    }

    /// True when the selected content fits within the usable space and limit.
    public static func fits(required: Int64, available: Int64, limit: Int64) -> Bool {
        required <= min(max(0, limit), usableBytes(available: available))
    }
}
