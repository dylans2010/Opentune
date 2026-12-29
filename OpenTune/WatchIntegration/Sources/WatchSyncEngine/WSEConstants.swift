import Foundation

/// Constants shared by the iPhone and the Apple Watch for WatchSyncEngine (WSE).
/// The engine replaces the old LCW synchronization path. Playback messages keep
/// using their own LCW channel.
public enum WSEConstants {
    /// Protocol version of the WSE envelope and payloads.
    public static let protocolVersion = 2
    /// Oldest WSE protocol version this build accepts.
    public static let minimumSupportedProtocolVersion = 2
    /// Library schema version carried in snapshot manifests and mutations.
    public static let schemaVersion = 1

    /// WatchConnectivity dictionary key carrying an encoded `WSEEnvelope`.
    public static let envelopeKey = "wse.envelope"
    /// Largest encoded envelope accepted over `sendMessage`.
    public static let maximumMessageBytes = 240_000
    /// Interactive commands older than this are refused instead of run late.
    public static let interactiveCommandLifetime: TimeInterval = 20

    /// Pairing code length and lifetime.
    public static let pairingCodeLength = 6
    public static let pairingCodeLifetime: TimeInterval = 300
    /// Wrong codes accepted for one generated code before it is burned.
    public static let maximumVerificationAttempts = 5

    /// Snapshot segments are split at this size when a compressed snapshot is
    /// larger. Small libraries travel as one file.
    public static let snapshotSegmentBytes = 8 * 1024 * 1024
    /// Compressed snapshots at or below this size may travel inline through
    /// `WCSession.sendMessageData` when the watch is reachable, skipping the
    /// system-scheduled file queue entirely. Larger snapshots keep the
    /// segmented file path.
    public static let inlineSnapshotThresholdBytes: Int64 = 256 * 1024
    /// Upper bound for an uncompressed snapshot accepted by the importer.
    public static let maximumSnapshotBytes: Int64 = 2 * 1024 * 1024 * 1024
    /// Maximum snapshot segments accepted for one snapshot.
    public static let maximumSnapshotSegments = 512

    /// How many revisions the change journal keeps before it can no longer
    /// serve an old watch and a replacement snapshot is required.
    public static let journalRetentionRevisions: Int64 = 2_000
    /// Maximum change records kept in the journal.
    public static let journalMaximumRecords = 20_000

    /// Acknowledgement records are kept this long for duplicate detection.
    public static let receiptRetention: TimeInterval = 7 * 24 * 60 * 60

    /// UserDefaults / file keys. Existing storage folders stay `OpenTune`.
    public static let installationIDKey = "wse.installationID"
    public static let accountScopeKey = "wse.accountScope"
    public static let lastSyncAtKey = "wse.lastSyncAt"
    public static let keychainService = "com.opentune.ios.watch"
    public static let keychainPairingSecret = "wse.pairing.secret"
    public static let keychainAuthorization = "wse.authorization.credential"

    public static let applicationContextKey = "wse.state"
    public static let userInfoKindKey = "wse.kind"
    public static let fileKindKey = "wse.file.kind"
    public static let transferIDKey = "wse.transferID"
    public static let snapshotIDKey = "wse.snapshotID"
    public static let segmentIndexKey = "wse.segment.index"
    public static let segmentCountKey = "wse.segment.count"

    /// Storage roots in the app containers. The folder name is intentionally
    /// unchanged so existing watch data keeps loading.
    public static let watchStorageFolder = "OpenTune/Watch"
    public static let connectStorageFolder = "OpenTune/WatchConnect"
    public static let engineFolder = "WatchSyncEngine"
}

/// Compression algorithms available through Apple's Compression framework.
public enum WSECompressionAlgorithm: String, Codable, Sendable, CaseIterable {
    case lzfse
    case lz4
    case zlib
}
