import Foundation

/// Every portable intelligence surface owned by the account.
public enum IntelligenceSystem: String, Codable, Sendable, CaseIterable {
    case recommendationKit
    case musicMemory
    case dj
    case intelligentShuffle
    case listeningStatistics
    case libraryIntelligence
    case rediscover
    case moodStations
}

/// A versioned, compressed and checksummed intelligence artifact.
///
/// Snapshotting the underlying learned state — not the resulting songs — is
/// what lets a new device continue from the established profile instead of
/// behaving like a new listener.
public struct IntelligenceSnapshotEnvelope: Codable, Hashable, Sendable, Equatable {
    public var accountID: OpenTunesUserID
    public var system: IntelligenceSystem
    public var schemaVersion: Int
    public var algorithmVersion: String
    public var modelVersion: String
    public var revision: Int64
    public var createdAt: Date
    /// SHA-256 of the *uncompressed* payload.
    public var checksum: String
    /// `zlib` today; the field makes a future encoding a schema change.
    public var encoding: String
    /// Declared compatibility tags, e.g. `["ios","macos","recommendation-kit-4"]`.
    public var compatibility: [String]
    /// Compressed payload.
    public var payload: Data

    public init(
        accountID: OpenTunesUserID,
        system: IntelligenceSystem,
        schemaVersion: Int,
        algorithmVersion: String,
        modelVersion: String,
        revision: Int64,
        createdAt: Date,
        checksum: String,
        encoding: String,
        compatibility: [String],
        payload: Data
    ) {
        self.accountID = accountID
        self.system = system
        self.schemaVersion = schemaVersion
        self.algorithmVersion = algorithmVersion
        self.modelVersion = modelVersion
        self.revision = revision
        self.createdAt = createdAt
        self.checksum = checksum
        self.encoding = encoding
        self.compatibility = compatibility
        self.payload = payload
    }
}

public enum IntelligenceSnapshotCodec {
    public static let encoding = "zlib"

    public static func seal(
        payload: Data,
        accountID: OpenTunesUserID,
        system: IntelligenceSystem,
        schemaVersion: Int,
        algorithmVersion: String,
        modelVersion: String,
        revision: Int64,
        compatibility: [String],
        createdAt: Date = Date()
    ) throws -> IntelligenceSnapshotEnvelope {
        let compressed = try CloudCompression.compress(payload)
        return IntelligenceSnapshotEnvelope(
            accountID: accountID,
            system: system,
            schemaVersion: schemaVersion,
            algorithmVersion: algorithmVersion,
            modelVersion: modelVersion,
            revision: revision,
            createdAt: createdAt,
            checksum: CloudDigest.sha256Hex(payload),
            encoding: encoding,
            compatibility: compatibility,
            payload: compressed
        )
    }

    /// Verifies integrity and encoding, then returns the original payload.
    public static func open(_ envelope: IntelligenceSnapshotEnvelope) throws -> Data {
        guard envelope.encoding == encoding else {
            throw CloudError.invalidPayload("Unsupported intelligence snapshot encoding.")
        }
        let raw = try CloudCompression.decompress(envelope.payload)
        guard CloudDigest.sha256Hex(raw) == envelope.checksum else {
            throw CloudError.invalidPayload("Intelligence snapshot failed its integrity check.")
        }
        return raw
    }

    /// `true` when a device with `schemaVersion` can read `envelope`.
    public static func isCompatible(_ envelope: IntelligenceSnapshotEnvelope, withSchema schemaVersion: Int) -> Bool {
        envelope.schemaVersion <= schemaVersion
    }
}

/// Where a snapshot should be stored. Large artifacts go to Cloud Storage
/// instead of oversized Firestore documents.
public struct IntelligenceSnapshotArtifact: Sendable, Equatable {
    public enum Storage: Sendable, Equatable {
        case inline(IntelligenceSnapshotEnvelope)
        case object(ObjectArtifact)
    }

    public var storage: Storage
    public var revision: Int64

    public init(storage: Storage, revision: Int64) {
        self.storage = storage
        self.revision = revision
    }
}

/// Descriptor for a compressed artifact uploaded to Cloud Storage.
public struct ObjectArtifact: Sendable, Hashable, Equatable {
    public var accountID: OpenTunesUserID
    public var path: String
    public var checksum: String
    public var byteCount: Int
    public var contentType: String
    public var compressed: Data

    public init(
        accountID: OpenTunesUserID,
        path: String,
        checksum: String,
        byteCount: Int,
        contentType: String,
        compressed: Data
    ) {
        self.accountID = accountID
        self.path = path
        self.checksum = checksum
        self.byteCount = byteCount
        self.contentType = contentType
        self.compressed = compressed
    }
}

public enum IntelligenceSnapshotPolicy {
    /// Firestore documents must stay well under its 1 MiB limit.
    public static let maxInlineBytes = 700_000

    public static func plan(
        envelope: IntelligenceSnapshotEnvelope
    ) -> IntelligenceSnapshotArtifact {
        if envelope.payload.count <= maxInlineBytes {
            return IntelligenceSnapshotArtifact(storage: .inline(envelope), revision: envelope.revision)
        }
        let path = "accounts/\(envelope.accountID.rawValue)/intelligence/\(envelope.system.rawValue)/\(envelope.revision).zlib"
        let artifact = ObjectArtifact(
            accountID: envelope.accountID,
            path: path,
            checksum: envelope.checksum,
            byteCount: envelope.payload.count,
            contentType: "application/zlib",
            compressed: envelope.payload
        )
        return IntelligenceSnapshotArtifact(storage: .object(artifact), revision: envelope.revision)
    }
}
