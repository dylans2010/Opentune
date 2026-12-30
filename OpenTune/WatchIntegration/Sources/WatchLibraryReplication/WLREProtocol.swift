import CryptoKit
import Foundation

/// WatchLibraryReplicationEngine (WLRE) — shared protocol types.
///
/// The iPhone and the Apple Watch are two independently executing nodes. Every
/// message is a self-describing, idempotent `WLRETransportEnvelope`. Signed URLs,
/// tokens and raw account identifiers never travel inside these types.
public enum WLREConstants {
    /// Version of the application-level replication protocol.
    public static let protocolVersion = 1
    /// Oldest protocol version this build accepts.
    public static let minimumSupportedProtocolVersion = 1

    /// WatchConnectivity dictionary keys. Every WLRE dictionary carries
    /// `wlre.envelope`; files also carry the remaining keys as metadata so the
    /// receiver can move the temporary file before the delegate returns.
    public static let envelopeKey = "wlre.envelope"
    public static let kindKey = "wlre.kind"
    public static let operationIDKey = "wlre.operationID"
    public static let manifestIDKey = "wlre.manifestID"
    public static let pageIndexKey = "wlre.pageIndex"
    public static let assetIDKey = "wlre.assetID"
    public static let assetVersionKey = "wlre.assetVersion"
    public static let sha256Key = "wlre.sha256"
    public static let byteCountKey = "wlre.byteCount"
    public static let fileExtensionKey = "wlre.fileExtension"
    public static let replicationSessionIDKey = "wlre.replicationSessionID"

    /// Largest encoded envelope accepted over `sendMessage` / user info.
    public static let maximumMessageBytes = 240_000
    /// Target serialized size of one manifest page. Pages are kept well below
    /// the transport limit so a page fits in one durable user-info message and
    /// the receiver never has to hold the whole library in memory.
    public static let manifestPageTargetBytes = 96 * 1024
    /// Hard cap on records per manifest page.
    public static let manifestPageMaximumRecords = 250
    /// Records per inventory page.
    public static let inventoryPageRecords = 500
    /// Space always kept free on the Apple Watch.
    public static let safetyReserveBytes: Int64 = 128 * 1024 * 1024

    /// Adaptive transfer window defaults. These are engineering policies, not
    /// platform limits.
    public static let defaultWindowFiles = 8
    public static let defaultWindowFilesConstrained = 3
    public static let defaultWindowBytes: Int64 = 512 * 1024 * 1024

    /// Receipts are kept this long on the sender for acknowledgement recovery.
    public static let receiptRetention: TimeInterval = 14 * 24 * 60 * 60
    /// Event journal retention.
    public static let eventJournalMaximumRows = 5_000
    public static let eventJournalMaximumAge: TimeInterval = 14 * 24 * 60 * 60
    /// A storage reservation that has not been reconciled expires.
    public static let reservationLifetime: TimeInterval = 6 * 60 * 60
    /// Oldest manifest revisions kept locally.
    public static let retainedLibraryRevisions = 3
}

/// Application-level message kinds. Raw values are stable strings because they
/// travel inside `payloadKind` and WatchConnectivity metadata.
public enum WLREMessageKind: String, Codable, Sendable, CaseIterable {
    case libraryManifest
    case libraryManifestPage
    case libraryManifestPageRequest
    case libraryAudioAsset
    case libraryReceipt
    case libraryInventoryDigest
    case libraryInventoryPage
    case libraryInventoryRequest
    case libraryReconciliation
    case libraryStorageReport
    case libraryFailure
    case libraryControl
    case libraryCompletion
}

/// Versioned envelope for every application-level operation.
public struct WLRETransportEnvelope: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var operationID: UUID
    public var replicationSessionID: UUID
    public var accountID: String
    public var targetDeviceID: String
    public var manifestID: UUID?
    public var assetID: String?
    public var assetVersion: String?
    public var payloadKind: String
    public var expectedByteCount: Int64?
    public var sha256: String?
    public var createdAt: Date
    public var pageIndex: Int?
    public var pageCount: Int?
    /// Small JSON payload. Large payloads travel as files instead.
    public var payload: Data?

    public init(
        protocolVersion: Int = WLREConstants.protocolVersion,
        operationID: UUID = UUID(),
        replicationSessionID: UUID,
        accountID: String,
        targetDeviceID: String,
        manifestID: UUID? = nil,
        assetID: String? = nil,
        assetVersion: String? = nil,
        payloadKind: WLREMessageKind,
        expectedByteCount: Int64? = nil,
        sha256: String? = nil,
        createdAt: Date = Date(),
        pageIndex: Int? = nil,
        pageCount: Int? = nil,
        payload: Data? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.operationID = operationID
        self.replicationSessionID = replicationSessionID
        self.accountID = accountID
        self.targetDeviceID = targetDeviceID
        self.manifestID = manifestID
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.payloadKind = payloadKind.rawValue
        self.expectedByteCount = expectedByteCount
        self.sha256 = sha256
        self.createdAt = createdAt
        self.pageIndex = pageIndex
        self.pageCount = pageCount
        self.payload = payload
    }

    public var kind: WLREMessageKind? { WLREMessageKind(rawValue: payloadKind) }

    public func encoded() throws -> Data {
        try WLRECodec.encode(self)
    }
}

public struct WLREValidationContext: Sendable {
    public var now: Date
    public var localDeviceID: String
    public var accountID: String?
    public var maximumProtocolVersion: Int
    public var allowUnpairedAccount: Bool

    public init(
        now: Date = Date(),
        localDeviceID: String,
        accountID: String?,
        maximumProtocolVersion: Int = WLREConstants.protocolVersion,
        allowUnpairedAccount: Bool = false
    ) {
        self.now = now
        self.localDeviceID = localDeviceID
        self.accountID = accountID
        self.maximumProtocolVersion = maximumProtocolVersion
        self.allowUnpairedAccount = allowUnpairedAccount
    }
}

public enum WLREProtocolError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedProtocolVersion(Int)
    case missingAccount
    case accountMismatch
    case deviceMismatch(expected: String, actual: String)
    case invalidOperationIdentifier
    case unsupportedPayloadKind(String)
    case invalidAssetIdentifier(String)
    case invalidByteCount(Int64)
    case invalidDigest(String)
    case invalidPageIndex(Int)
    case payloadTooLarge(Int)
    case malformedEnvelope

    public var errorDescription: String? {
        switch self {
        case .unsupportedProtocolVersion(let version): return "Unsupported replication protocol version \(version)."
        case .missingAccount: return "The replication envelope has no account scope."
        case .accountMismatch: return "The replication envelope belongs to a different account."
        case .deviceMismatch: return "The replication envelope targets a different device."
        case .invalidOperationIdentifier: return "The replication envelope has an invalid operation identifier."
        case .unsupportedPayloadKind(let kind): return "Unsupported replication payload kind \(kind)."
        case .invalidAssetIdentifier(let value): return "The replication asset identifier is not safe: \(value)."
        case .invalidByteCount(let value): return "The replication envelope has an invalid byte count: \(value)."
        case .invalidDigest(let value): return "The replication envelope has an invalid digest: \(value)."
        case .invalidPageIndex(let value): return "The replication envelope has an invalid page index: \(value)."
        case .payloadTooLarge(let count): return "The replication envelope is too large: \(count) bytes."
        case .malformedEnvelope: return "The replication envelope could not be read."
        }
    }
}

extension WLRETransportEnvelope {
    /// Rejects envelopes this node cannot trust. Incoming metadata is treated
    /// as untrusted input: identifiers, account ownership, target device, sizes
    /// and digest formats are all checked before any file is touched.
    public func validate(_ context: WLREValidationContext) throws {
        guard protocolVersion >= WLREConstants.minimumSupportedProtocolVersion,
              protocolVersion <= context.maximumProtocolVersion else {
            throw WLREProtocolError.unsupportedProtocolVersion(protocolVersion)
        }
        guard !accountID.isEmpty else { throw WLREProtocolError.missingAccount }
        if let expected = context.accountID, !expected.isEmpty, !context.allowUnpairedAccount {
            guard expected == accountID else { throw WLREProtocolError.accountMismatch }
        }
        guard targetDeviceID == context.localDeviceID else {
            throw WLREProtocolError.deviceMismatch(expected: context.localDeviceID, actual: targetDeviceID)
        }
        guard operationID.uuidString.count == 36 else { throw WLREProtocolError.invalidOperationIdentifier }
        guard kind != nil else { throw WLREProtocolError.unsupportedPayloadKind(payloadKind) }
        if let assetID {
            guard WLREIdentifierValidator.isSafeIdentifier(assetID) else {
                throw WLREProtocolError.invalidAssetIdentifier(assetID)
            }
        }
        if let assetVersion {
            guard WLREIdentifierValidator.isSafeIdentifier(assetVersion) else {
                throw WLREProtocolError.invalidAssetIdentifier(assetVersion)
            }
        }
        if let expectedByteCount {
            guard expectedByteCount >= 0 else { throw WLREProtocolError.invalidByteCount(expectedByteCount) }
        }
        if let sha256 {
            guard WLREDigest.isValidSHA256Hex(sha256) else { throw WLREProtocolError.invalidDigest(sha256) }
        }
        if let pageIndex {
            guard pageIndex >= 0 else { throw WLREProtocolError.invalidPageIndex(pageIndex) }
        }
        if let pageCount {
            guard pageCount >= 0 else { throw WLREProtocolError.invalidPageIndex(pageCount) }
        }
        if let payload, payload.count > WLREConstants.maximumMessageBytes { throw WLREProtocolError.payloadTooLarge(payload.count) }
    }
}

/// Safe identifier rules for asset ids, versions and file names. The rules
/// reject path traversal and separators so incoming metadata can never pick a
/// filesystem path.
public enum WLREIdentifierValidator {
    public static func isSafeIdentifier(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 200 else { return false }
        guard !value.contains("/"), !value.contains("\\"), !value.contains(".."), !value.contains("\0") else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "-_.:".unicodeScalars.contains(scalar))
        }
    }

    /// Stable, sanitized file-system component derived from an identifier.
    /// Anything unsafe is replaced by its SHA-256 so two different unsafe ids
    /// never collide.
    public static func sanitizedComponent(_ value: String) -> String {
        if isSafeIdentifier(value), !value.hasPrefix(".") {
            return value
        }
        return "h-" + WLREDigest.sha256Hex(of: Data(value.utf8)).prefix(32)
    }
}

// MARK: - Eligibility and ledger states

public enum WLREAssetEligibility: String, Codable, Sendable, CaseIterable {
    case eligibleLocal
    case eligibleRemote
    case requiresSourceResolution
    case temporarilyUnavailable
    case authorizationRequired
    case protectedContent
    case unsupportedFormat
    case permanentlyUnavailable

    /// True when the engine must keep trying to obtain playable bytes for this
    /// asset while the library still references it.
    public var isEligible: Bool {
        switch self {
        case .eligibleLocal, .eligibleRemote, .requiresSourceResolution, .temporarilyUnavailable:
            return true
        default:
            return false
        }
    }

    /// True when the asset can never become playable offline (DRM, unsupported
    /// container, removed from the provider). These are reported separately and
    /// never block the completion barrier for downloadable music.
    public var isPermanentlyUnavailable: Bool {
        switch self {
        case .protectedContent, .unsupportedFormat, .permanentlyUnavailable:
            return true
        default:
            return false
        }
    }

    public var title: String {
        switch self {
        case .eligibleLocal: return "On this iPhone"
        case .eligibleRemote: return "Can download"
        case .requiresSourceResolution: return "Resolving source"
        case .temporarilyUnavailable: return "Temporarily unavailable"
        case .authorizationRequired: return "Sign in required"
        case .protectedContent: return "Protected content"
        case .unsupportedFormat: return "Unsupported format"
        case .permanentlyUnavailable: return "Not available"
        }
    }
}

public enum WLREPreparationState: String, Codable, Sendable, CaseIterable {
    case none
    case pending
    case resolvingSource
    case downloading
    case verifyingSource
    case prepared
    case unavailable
    case failed
}

public enum WLRETransportState: String, Codable, Sendable, CaseIterable {
    case none
    case queued
    case submitted
    case completed
    case failed
    case cancelled
}

public enum WLREVerificationState: String, Codable, Sendable, CaseIterable {
    case none
    case pending
    case verified
    case failed
}

public enum WLREInstallationState: String, Codable, Sendable, CaseIterable {
    case none
    case installed
    case availableOffline
    case rejected
}

public enum WLREReceiptStage: String, Codable, Sendable, CaseIterable, Comparable {
    case durablyReceived
    case verificationPending
    case verified
    case installed
    case availableOffline
    case rejected

    private var order: Int {
        switch self {
        case .durablyReceived: return 0
        case .verificationPending: return 1
        case .verified: return 2
        case .installed: return 3
        case .availableOffline: return 4
        case .rejected: return -1
        }
    }

    public static func < (lhs: WLREReceiptStage, rhs: WLREReceiptStage) -> Bool {
        lhs.order < rhs.order
    }

    /// Never regress a verified installed asset because a delayed receipt for
    /// an earlier stage arrived.
    public func isEarlier(than other: WLREReceiptStage) -> Bool {
        other != .rejected && order < other.order
    }
}

public enum WLREFailureCategory: String, Codable, Sendable, CaseIterable {
    case temporaryConnectivity
    case systemSchedulingDelay
    case sessionActivation
    case remoteSourceResolution
    case expiredSourceAuthorization
    case insufficientPhoneStorage
    case insufficientWatchStorage
    case unknownStorageCapacity
    case filePreparation
    case fileTransport
    case invalidIncomingMetadata
    case checksumMismatch
    case unsupportedAudioFormat
    case databaseTransaction
    case missingManifestPage
    case accountMismatch
    case deviceMismatch
    case permanentContentRestriction
    case storageReservationExpired
    case interrupted

    /// Transient failures keep the asset in the desired library and retry with
    /// category-specific backoff.
    public var isTransient: Bool {
        switch self {
        case .permanentContentRestriction, .unsupportedAudioFormat, .accountMismatch, .deviceMismatch, .invalidIncomingMetadata:
            return false
        default:
            return true
        }
    }

    /// Base delay before the next attempt.
    public var baseDelay: TimeInterval {
        switch self {
        case .temporaryConnectivity: return 20
        case .systemSchedulingDelay: return 120
        case .sessionActivation: return 30
        case .remoteSourceResolution: return 60
        case .expiredSourceAuthorization: return 30
        case .insufficientPhoneStorage: return 120
        case .insufficientWatchStorage: return 900
        case .unknownStorageCapacity: return 120
        case .filePreparation: return 30
        case .fileTransport: return 30
        case .checksumMismatch: return 15
        case .databaseTransaction: return 10
        case .missingManifestPage: return 20
        case .storageReservationExpired: return 5
        case .interrupted: return 10
        case .invalidIncomingMetadata, .unsupportedAudioFormat, .accountMismatch, .deviceMismatch, .permanentContentRestriction:
            return 3600
        }
    }

    public var maximumDelay: TimeInterval {
        switch self {
        case .insufficientWatchStorage: return 6 * 60 * 60
        case .unknownStorageCapacity: return 30 * 60
        default: return 2 * 60 * 60
        }
    }

    /// Short user-facing summary; never contains URLs, tokens or account ids.
    public var summary: String {
        switch self {
        case .temporaryConnectivity: return "Waiting for the connection."
        case .systemSchedulingDelay: return "Waiting for watchOS to schedule the transfer."
        case .sessionActivation: return "The watch connection is not active yet."
        case .remoteSourceResolution: return "The audio source could not be resolved."
        case .expiredSourceAuthorization: return "The audio source authorization expired."
        case .insufficientPhoneStorage: return "This iPhone needs more free space."
        case .insufficientWatchStorage: return "This Apple Watch needs more free space."
        case .unknownStorageCapacity: return "Apple Watch storage could not be measured."
        case .filePreparation: return "The audio file could not be prepared."
        case .fileTransport: return "The transfer was interrupted."
        case .invalidIncomingMetadata: return "A transfer was refused for safety."
        case .checksumMismatch: return "The received file did not match its checksum."
        case .unsupportedAudioFormat: return "This audio format is not supported."
        case .databaseTransaction: return "The library database could not be updated."
        case .missingManifestPage: return "A library part is missing."
        case .accountMismatch: return "The transfer belongs to a different account."
        case .deviceMismatch: return "The transfer was for a different Apple Watch."
        case .permanentContentRestriction: return "This song cannot be downloaded."
        case .storageReservationExpired: return "A storage reservation expired."
        case .interrupted: return "The operation was interrupted."
        }
    }
}

// MARK: - Receipts, inventory, storage

public struct WLREReceipt: Codable, Sendable, Equatable {
    public var receiptID: UUID
    public var operationID: UUID
    public var replicationSessionID: UUID?
    public var manifestID: UUID?
    public var assetID: String?
    public var assetVersion: String?
    public var deviceID: String
    public var accountID: String
    public var stage: WLREReceiptStage
    public var actualByteCount: Int64?
    public var verifiedSHA256: String?
    public var failureCategory: WLREFailureCategory?
    public var failureMessage: String?
    public var committedRevision: Int64?
    public var createdAt: Date

    public init(
        receiptID: UUID = UUID(),
        operationID: UUID,
        replicationSessionID: UUID? = nil,
        manifestID: UUID? = nil,
        assetID: String? = nil,
        assetVersion: String? = nil,
        deviceID: String,
        accountID: String,
        stage: WLREReceiptStage,
        actualByteCount: Int64? = nil,
        verifiedSHA256: String? = nil,
        failureCategory: WLREFailureCategory? = nil,
        failureMessage: String? = nil,
        committedRevision: Int64? = nil,
        createdAt: Date = Date()
    ) {
        self.receiptID = receiptID
        self.operationID = operationID
        self.replicationSessionID = replicationSessionID
        self.manifestID = manifestID
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.deviceID = deviceID
        self.accountID = accountID
        self.stage = stage
        self.actualByteCount = actualByteCount
        self.verifiedSHA256 = verifiedSHA256
        self.failureCategory = failureCategory
        self.failureMessage = failureMessage
        self.committedRevision = committedRevision
        self.createdAt = createdAt
    }
}

public struct WLREInventoryEntry: Codable, Sendable, Equatable, Hashable {
    public var assetID: String
    public var assetVersion: String
    public var sha256: String
    public var byteCount: Int64

    public init(assetID: String, assetVersion: String, sha256: String, byteCount: Int64) {
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.sha256 = sha256
        self.byteCount = byteCount
    }
}

public struct WLREInventoryDigest: Codable, Sendable, Equatable {
    public var accountID: String
    public var deviceID: String
    public var manifestID: UUID?
    public var libraryRevision: Int64
    public var entryCount: Int
    public var digest: String
    public var generatedAt: Date

    public init(
        accountID: String,
        deviceID: String,
        manifestID: UUID?,
        libraryRevision: Int64,
        entryCount: Int,
        digest: String,
        generatedAt: Date = Date()
    ) {
        self.accountID = accountID
        self.deviceID = deviceID
        self.manifestID = manifestID
        self.libraryRevision = libraryRevision
        self.entryCount = entryCount
        self.digest = digest
        self.generatedAt = generatedAt
    }
}

public struct WLREInventoryPage: Codable, Sendable, Equatable {
    public var accountID: String
    public var deviceID: String
    public var pageIndex: Int
    public var pageCount: Int
    public var entries: [WLREInventoryEntry]
    public var digest: String
}

public struct WLREStorageReport: Codable, Sendable, Equatable {
    public var state: WLREStorageCapacityState
    public var totalBytes: Int64?
    public var permanentAudioBytes: Int64
    public var artworkBytes: Int64
    public var lyricsBytes: Int64
    public var databaseBytes: Int64
    public var stagingBytes: Int64
    public var reservedBytes: Int64
    public var safetyReserveBytes: Int64
    public var measuredAt: Date

    public init(
        state: WLREStorageCapacityState,
        totalBytes: Int64? = nil,
        permanentAudioBytes: Int64 = 0,
        artworkBytes: Int64 = 0,
        lyricsBytes: Int64 = 0,
        databaseBytes: Int64 = 0,
        stagingBytes: Int64 = 0,
        reservedBytes: Int64 = 0,
        safetyReserveBytes: Int64 = WLREConstants.safetyReserveBytes,
        measuredAt: Date = Date()
    ) {
        self.state = state
        self.totalBytes = totalBytes
        self.permanentAudioBytes = permanentAudioBytes
        self.artworkBytes = artworkBytes
        self.lyricsBytes = lyricsBytes
        self.databaseBytes = databaseBytes
        self.stagingBytes = stagingBytes
        self.reservedBytes = reservedBytes
        self.safetyReserveBytes = safetyReserveBytes
        self.measuredAt = measuredAt
    }

    /// Available bytes the watch can still accept for new audio. Returns nil
    /// when capacity is unknown — never zero.
    public func usableBytesForNewAudio() -> Int64? {
        guard case .known(let available) = state else { return nil }
        let used = WLREStorageMath.addingClamped(permanentAudioBytes, artworkBytes)
        let withLyrics = WLREStorageMath.addingClamped(used, lyricsBytes)
        let withStaging = WLREStorageMath.addingClamped(withLyrics, stagingBytes)
        let withReserved = WLREStorageMath.addingClamped(withStaging, reservedBytes)
        let withReserve = WLREStorageMath.addingClamped(withReserved, safetyReserveBytes)
        return max(0, available - withReserve)
    }
}

/// Explicit storage state. A failed capacity query is never zero available
/// bytes.
public enum WLREStorageCapacityState: Codable, Sendable, Equatable {
    case known(availableBytes: Int64)
    case unknown
    case temporarilyUnavailable
    case insufficient(requiredBytes: Int64)

    public var knownAvailableBytes: Int64? {
        if case .known(let bytes) = self { return bytes }
        return nil
    }

    public var title: String {
        switch self {
        case .known(let bytes): return "\(WLREFormatter.bytes(bytes)) available"
        case .unknown: return "Storage unknown"
        case .temporarilyUnavailable: return "Storage temporarily unavailable"
        case .insufficient(let required): return "Needs \(WLREFormatter.bytes(required)) more"
        }
    }
}

public enum WLREFormatter {
    public static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        return formatter.string(fromByteCount: max(0, value))
    }
}

// MARK: - Library manifest types

public enum WLRELibraryEntityType: String, Codable, Sendable, CaseIterable {
    case track
    case audioAsset
    case playlist
    case playlistEntry
    case album
    case artist
    case favorite
    case savedAlbum
    case savedArtist
}

/// One entity record inside a manifest page. Optional fields keep the wire
/// format additive; a track only references an audio asset, so an unavailable
/// artwork or lyrics resource can never block audio playback.
public struct WLRELibraryEntityRecord: Codable, Sendable, Equatable {
    public var entityType: WLRELibraryEntityType
    public var entityID: String
    public var parentID: String?
    public var position: Int?
    public var title: String?
    public var artist: String?
    public var album: String?
    public var durationMs: Int64?
    public var artworkURL: String?
    public var providerID: String?
    public var isLocal: Bool?
    public var isExplicit: Bool?
    public var trackID: String?
    public var assetID: String?
    public var assetVersion: String?
    public var assetFormat: String?
    public var eligibility: WLREAssetEligibility?
    public var byteCount: Int64?
    public var sha256: String?
    public var trackIDs: [String]?
    public var playlists: [String]?
    public var addedAt: Date?
    public var playCount: Int?
    public var lastPlayedAt: Date?

    public init(
        entityType: WLRELibraryEntityType,
        entityID: String,
        parentID: String? = nil,
        position: Int? = nil,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        durationMs: Int64? = nil,
        artworkURL: String? = nil,
        providerID: String? = nil,
        isLocal: Bool? = nil,
        isExplicit: Bool? = nil,
        trackID: String? = nil,
        assetID: String? = nil,
        assetVersion: String? = nil,
        assetFormat: String? = nil,
        eligibility: WLREAssetEligibility? = nil,
        byteCount: Int64? = nil,
        sha256: String? = nil,
        trackIDs: [String]? = nil,
        playlists: [String]? = nil,
        addedAt: Date? = nil,
        playCount: Int? = nil,
        lastPlayedAt: Date? = nil
    ) {
        self.entityType = entityType
        self.entityID = entityID
        self.parentID = parentID
        self.position = position
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.artworkURL = artworkURL
        self.providerID = providerID
        self.isLocal = isLocal
        self.isExplicit = isExplicit
        self.trackID = trackID
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.assetFormat = assetFormat
        self.eligibility = eligibility
        self.byteCount = byteCount
        self.sha256 = sha256
        self.trackIDs = trackIDs
        self.playlists = playlists
        self.addedAt = addedAt
        self.playCount = playCount
        self.lastPlayedAt = lastPlayedAt
    }

    /// Deterministic key used for de-duplication and ordering.
    public var canonicalKey: String {
        "\(entityType.rawValue)|\(parentID ?? "")|\(position.map(String.init) ?? "")|\(entityID)"
    }
}

public struct WLREManifestPageReference: Codable, Sendable, Equatable {
    public var pageIndex: Int
    public var entityType: WLRELibraryEntityType
    public var recordCount: Int
    public var digest: String
    public var byteCount: Int

    public init(pageIndex: Int, entityType: WLRELibraryEntityType, recordCount: Int, digest: String, byteCount: Int) {
        self.pageIndex = pageIndex
        self.entityType = entityType
        self.recordCount = recordCount
        self.digest = digest
        self.byteCount = byteCount
    }
}

public struct WLREManifestRoot: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var manifestID: UUID
    public var accountID: String
    public var targetDeviceID: String
    public var libraryRevision: Int64
    public var createdAt: Date
    public var expectedEntityCount: Int
    public var expectedUniqueAssetCount: Int
    public var expectedPlaylistCount: Int
    public var expectedPageCount: Int
    public var expectedEligibleAudioBytes: Int64
    public var pageIndex: [WLREManifestPageReference]
    public var rootDigest: String
    /// Digest over the canonical desired asset list (assetID|version|sha256).
    public var desiredAssetDigest: String

    public init(
        protocolVersion: Int = WLREConstants.protocolVersion,
        manifestID: UUID,
        accountID: String,
        targetDeviceID: String,
        libraryRevision: Int64,
        createdAt: Date = Date(),
        expectedEntityCount: Int,
        expectedUniqueAssetCount: Int,
        expectedPlaylistCount: Int,
        expectedPageCount: Int,
        expectedEligibleAudioBytes: Int64,
        pageIndex: [WLREManifestPageReference],
        rootDigest: String,
        desiredAssetDigest: String
    ) {
        self.protocolVersion = protocolVersion
        self.manifestID = manifestID
        self.accountID = accountID
        self.targetDeviceID = targetDeviceID
        self.libraryRevision = libraryRevision
        self.createdAt = createdAt
        self.expectedEntityCount = expectedEntityCount
        self.expectedUniqueAssetCount = expectedUniqueAssetCount
        self.expectedPlaylistCount = expectedPlaylistCount
        self.expectedPageCount = expectedPageCount
        self.expectedEligibleAudioBytes = expectedEligibleAudioBytes
        self.pageIndex = pageIndex
        self.rootDigest = rootDigest
        self.desiredAssetDigest = desiredAssetDigest
    }
}

public struct WLREManifestPage: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var manifestID: UUID
    public var accountID: String
    public var targetDeviceID: String
    public var libraryRevision: Int64
    public var pageIndex: Int
    public var entityType: WLRELibraryEntityType
    public var records: [WLRELibraryEntityRecord]
    public var recordCount: Int
    public var digest: String

    public init(
        protocolVersion: Int = WLREConstants.protocolVersion,
        manifestID: UUID,
        accountID: String,
        targetDeviceID: String,
        libraryRevision: Int64,
        pageIndex: Int,
        entityType: WLRELibraryEntityType,
        records: [WLRELibraryEntityRecord],
        recordCount: Int,
        digest: String
    ) {
        self.protocolVersion = protocolVersion
        self.manifestID = manifestID
        self.accountID = accountID
        self.targetDeviceID = targetDeviceID
        self.libraryRevision = libraryRevision
        self.pageIndex = pageIndex
        self.entityType = entityType
        self.records = records
        self.recordCount = recordCount
        self.digest = digest
    }
}

/// Desired audio asset derived from the manifest. This is the logical unit the
/// replication ledger tracks.
public struct WLREDesiredAsset: Codable, Sendable, Equatable, Hashable {
    public var assetID: String
    public var trackID: String
    public var assetVersion: String
    public var eligibility: WLREAssetEligibility
    public var expectedByteCount: Int64?
    public var expectedSHA256: String?
    public var format: String?
    public var sourceKey: String?

    public init(
        assetID: String,
        trackID: String,
        assetVersion: String,
        eligibility: WLREAssetEligibility,
        expectedByteCount: Int64? = nil,
        expectedSHA256: String? = nil,
        format: String? = nil,
        sourceKey: String? = nil
    ) {
        self.assetID = assetID
        self.trackID = trackID
        self.assetVersion = assetVersion
        self.eligibility = eligibility
        self.expectedByteCount = expectedByteCount
        self.expectedSHA256 = expectedSHA256
        self.format = format
        self.sourceKey = sourceKey
    }
}

/// Per-asset replication ledger entry. Preparation, transport, verification
/// and installation are separate states; no boolean stands in for the whole
/// lifecycle.
public struct WLREAssetLedgerEntry: Codable, Sendable, Equatable {
    public var assetID: String
    public var trackID: String
    public var accountID: String
    public var targetDeviceID: String
    public var desiredRevision: Int64
    public var assetVersion: String
    public var eligibility: WLREAssetEligibility
    public var preparationState: WLREPreparationState
    public var transportState: WLRETransportState
    public var verificationState: WLREVerificationState
    public var installationState: WLREInstallationState
    public var expectedByteCount: Int64?
    public var receivedByteCount: Int64?
    public var expectedSHA256: String?
    public var verifiedSHA256: String?
    public var sourceFilePath: String?
    public var destinationFilePath: String?
    public var attemptCount: Int
    public var lastErrorDomain: String?
    public var lastErrorCode: String?
    public var nextRetryDate: Date?
    public var format: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var verifiedAt: Date?

    public init(
        assetID: String,
        trackID: String,
        accountID: String,
        targetDeviceID: String,
        desiredRevision: Int64,
        assetVersion: String,
        eligibility: WLREAssetEligibility,
        preparationState: WLREPreparationState = .none,
        transportState: WLRETransportState = .none,
        verificationState: WLREVerificationState = .none,
        installationState: WLREInstallationState = .none,
        expectedByteCount: Int64? = nil,
        receivedByteCount: Int64? = nil,
        expectedSHA256: String? = nil,
        verifiedSHA256: String? = nil,
        sourceFilePath: String? = nil,
        destinationFilePath: String? = nil,
        attemptCount: Int = 0,
        lastErrorDomain: String? = nil,
        lastErrorCode: String? = nil,
        nextRetryDate: Date? = nil,
        format: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        verifiedAt: Date? = nil
    ) {
        self.assetID = assetID
        self.trackID = trackID
        self.accountID = accountID
        self.targetDeviceID = targetDeviceID
        self.desiredRevision = desiredRevision
        self.assetVersion = assetVersion
        self.eligibility = eligibility
        self.preparationState = preparationState
        self.transportState = transportState
        self.verificationState = verificationState
        self.installationState = installationState
        self.expectedByteCount = expectedByteCount
        self.receivedByteCount = receivedByteCount
        self.expectedSHA256 = expectedSHA256
        self.verifiedSHA256 = verifiedSHA256
        self.sourceFilePath = sourceFilePath
        self.destinationFilePath = destinationFilePath
        self.attemptCount = attemptCount
        self.lastErrorDomain = lastErrorDomain
        self.lastErrorCode = lastErrorCode
        self.nextRetryDate = nextRetryDate
        self.format = format
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.verifiedAt = verifiedAt
    }

    public var isAvailableOfflineOnWatch: Bool {
        installationState == .availableOffline && verificationState == .verified
    }

    /// True when the sender has done all it can for this asset until the watch
    /// answers.
    public var isAwaitingWatch: Bool {
        transportState == .submitted || (transportState == .completed && installationState != .availableOffline)
    }
}

/// Transport job persisted before a file or message is handed to
/// WatchConnectivity. `dedupKey` prevents duplicate logical work.
public struct WLRETransportJob: Codable, Sendable, Equatable {
    public var operationID: UUID
    public var replicationSessionID: UUID
    public var accountID: String
    public var targetDeviceID: String
    public var manifestID: UUID?
    public var kind: WLREMessageKind
    public var assetID: String?
    public var assetVersion: String?
    public var pageIndex: Int?
    public var state: WLRETransportState
    public var sourceFilePath: String?
    public var payloadData: Data?
    public var expectedByteCount: Int64?
    public var sha256: String?
    public var attemptCount: Int
    public var nextRetryDate: Date?
    public var submittedAt: Date?
    public var completedAt: Date?
    public var lastErrorDomain: String?
    public var lastErrorCode: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        operationID: UUID = UUID(),
        replicationSessionID: UUID,
        accountID: String,
        targetDeviceID: String,
        manifestID: UUID? = nil,
        kind: WLREMessageKind,
        assetID: String? = nil,
        assetVersion: String? = nil,
        pageIndex: Int? = nil,
        state: WLRETransportState = .queued,
        sourceFilePath: String? = nil,
        payloadData: Data? = nil,
        expectedByteCount: Int64? = nil,
        sha256: String? = nil,
        attemptCount: Int = 0,
        nextRetryDate: Date? = nil,
        submittedAt: Date? = nil,
        completedAt: Date? = nil,
        lastErrorDomain: String? = nil,
        lastErrorCode: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.operationID = operationID
        self.replicationSessionID = replicationSessionID
        self.accountID = accountID
        self.targetDeviceID = targetDeviceID
        self.manifestID = manifestID
        self.kind = kind
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.pageIndex = pageIndex
        self.state = state
        self.sourceFilePath = sourceFilePath
        self.payloadData = payloadData
        self.expectedByteCount = expectedByteCount
        self.sha256 = sha256
        self.attemptCount = attemptCount
        self.nextRetryDate = nextRetryDate
        self.submittedAt = submittedAt
        self.completedAt = completedAt
        self.lastErrorDomain = lastErrorDomain
        self.lastErrorCode = lastErrorCode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var dedupKey: String {
        [
            accountID,
            targetDeviceID,
            kind.rawValue,
            manifestID?.uuidString ?? "",
            pageIndex.map(String.init) ?? "",
            assetID ?? "",
            assetVersion ?? "",
        ].joined(separator: "|")
    }

    public var isOutstanding: Bool {
        state == .queued || state == .submitted
    }
}

// MARK: - Codec and digests

/// Deterministic canonical JSON. Digests are always calculated over this
/// encoding so both nodes hash the same bytes.
public enum WLRECodec {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(type, from: data)
    }

    public static func encodeString<T: Encodable>(_ value: T) throws -> String {
        let data = try encode(value)
        guard let string = String(data: data, encoding: .utf8) else {
            throw WLREProtocolError.malformedEnvelope
        }
        return string
    }
}

public enum WLREDigest {
    public static func sha256Hex(of data: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: data)
        return hex(of: hasher.finalize())
    }

    public static func sha256Hex(of string: String) -> String {
        sha256Hex(of: Data(string.utf8))
    }

    public static func sha256Hex<T: Encodable>(canonical value: T) throws -> String {
        sha256Hex(of: try WLRECodec.encode(value))
    }

    /// Incremental, bounded-memory SHA-256 of a file. Reads at most 1 MiB at a
    /// time; the file is never loaded into memory.
    public static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hex(of: hasher.finalize())
    }

    public static func isValidSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 97 && scalar.value <= 102)
        }
    }

    private static func hex<D: Sequence>(of digest: D) -> String where D.Element == UInt8 {
        var result = ""
        result.reserveCapacity(64)
        for byte in digest {
            result += String(format: "%02x", byte)
        }
        return result
    }
}

/// Overflow-safe storage and size arithmetic shared by both nodes.
public enum WLREStorageMath {
    public static func addingClamped(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (value, overflow) = lhs.addingReportingOverflow(max(0, rhs))
        return overflow ? Int64.max : max(0, value)
    }

    public static func summingClamped<S: Sequence>(_ values: S) -> Int64 where S.Element == Int64 {
        var total: Int64 = 0
        for value in values {
            total = addingClamped(total, value)
        }
        return total
    }

    public static func multiplyingClamped(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (value, overflow) = max(0, lhs).multipliedReportingOverflow(by: max(0, rhs))
        return overflow ? Int64.max : value
    }

    /// Turns a probe result into an explicit capacity state. A nil reading is
    /// unknown, never zero.
    public static func capacityState(availableBytes: Int64?, probeFailed: Bool = false) -> WLREStorageCapacityState {
        guard let availableBytes else {
            return probeFailed ? .temporarilyUnavailable : .unknown
        }
        return .known(availableBytes: max(0, availableBytes))
    }
}
