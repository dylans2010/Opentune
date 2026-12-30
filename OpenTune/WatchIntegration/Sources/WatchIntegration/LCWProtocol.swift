import Foundation

/// Versioned, typed protocol shared by the iPhone app and the Listenify Watch
/// app. Every message travels inside an `LCWEnvelope`; the envelope is encoded
/// as JSON `Data` and placed in a WatchConnectivity dictionary under
/// `LCWEnvelopeKey`.
public enum LCWProtocol {
    /// Bumped when a message shape changes in a way an older peer cannot read.
    public static let currentVersion = 1
    /// The oldest version this build still accepts.
    public static let minimumSupportedVersion = 1
    /// Dictionary key that carries the encoded envelope.
    public static let envelopeKey = "lcw.envelope"
    /// The maximum age of an interactive command before it is refused.
    public static let interactiveCommandLifetime: TimeInterval = 20
    /// Upper bound for an encoded envelope sent with `sendMessage`.
    public static let maximumMessageBytes = 240_000
}

public enum LCWMessageType: String, Codable, Sendable, CaseIterable {
    // Handshake and capabilities
    case hello
    case helloReply
    case capabilityReport
    case ping
    case pong
    // Pairing
    case pairingRequest
    case pairingChallenge
    case pairingResponse
    case pairingApproved
    case pairingRejected
    case pairingCancelled
    // Account and registration
    case authorizationGrant
    case authorizationStatus
    case deviceRegistration
    case deviceRevocation
    // Playback
    case playbackCommand
    case playbackRequest
    case playbackSnapshot
    case playbackTransfer
    case queueCommand
    case queueSnapshot
    // Content
    case librarySnapshot
    /// One part of a library sent in parts (`LCWLibraryChunk`).
    case libraryChunk
    case playlistSnapshot
    case lyricsSnapshot
    case artworkRequest
    case artworkResponse
    case streamRequest
    case streamResponse
    // Synchronization
    case transferManifest
    case syncRequest
    case syncState
    case transferOffer
    case transferAcknowledgement
    case transferVerification
    case transferResult
    // Device state
    case settingsUpdate
    case storageReport
    case deviceRemoval
    case diagnostics
}

/// A rejection reason travels with rejected/unsupported messages so the UI can
/// say what really happened.
public enum LCWRejectReason: String, Codable, Sendable {
    case unsupportedProtocolVersion
    case expired
    case accountMismatch
    case unknownInstallation
    case notPaired
    case unauthorized
    case malformedPayload
    case duplicate
    case staleRevision
    case unsupportedCapability
    case storageFull
    case authorizationExpired
}

public struct LCWEnvelope: Codable, Sendable, Equatable {
    public var messageID: String
    public var protocolVersion: Int
    public var type: LCWMessageType
    public var originInstallationID: String
    public var destinationInstallationID: String?
    /// Hashed account reference — never an email, token or raw user id.
    public var accountScope: String?
    public var sentAt: Date
    public var expiresAt: Date?
    public var revision: Int64
    public var requiresAcknowledgement: Bool
    public var correlationID: String?
    public var payload: Data
    public var rejectReason: LCWRejectReason?

    public init(
        messageID: String = UUID().uuidString,
        protocolVersion: Int = LCWProtocol.currentVersion,
        type: LCWMessageType,
        originInstallationID: String,
        destinationInstallationID: String? = nil,
        accountScope: String? = nil,
        sentAt: Date = Date(),
        expiresAt: Date? = nil,
        revision: Int64 = 0,
        requiresAcknowledgement: Bool = false,
        correlationID: String? = nil,
        payload: Data = Data(),
        rejectReason: LCWRejectReason? = nil
    ) {
        self.messageID = messageID
        self.protocolVersion = protocolVersion
        self.type = type
        self.originInstallationID = originInstallationID
        self.destinationInstallationID = destinationInstallationID
        self.accountScope = accountScope
        self.sentAt = sentAt
        self.expiresAt = expiresAt
        self.revision = revision
        self.requiresAcknowledgement = requiresAcknowledgement
        self.correlationID = correlationID
        self.payload = payload
        self.rejectReason = rejectReason
    }

    /// An envelope carrying a typed Codable payload.
    public init<T: Encodable>(
        type: LCWMessageType,
        originInstallationID: String,
        destinationInstallationID: String? = nil,
        accountScope: String? = nil,
        expiresAt: Date? = nil,
        revision: Int64 = 0,
        requiresAcknowledgement: Bool = false,
        correlationID: String? = nil,
        rejectReason: LCWRejectReason? = nil,
        body: T
    ) throws {
        self.init(
            type: type,
            originInstallationID: originInstallationID,
            destinationInstallationID: destinationInstallationID,
            accountScope: accountScope,
            expiresAt: expiresAt,
            revision: revision,
            requiresAcknowledgement: requiresAcknowledgement,
            correlationID: correlationID,
            payload: try LCWCodec.encode(body),
            rejectReason: rejectReason
        )
    }

    public func decodePayload<T: Decodable>(_ type: T.Type) throws -> T {
        try LCWCodec.decode(type, from: payload)
    }
}

public enum LCWValidationError: Error, Equatable, Sendable {
    case unsupportedProtocolVersion(Int)
    case expired
    case accountMismatch
    case unknownOrigin(String)
    case unexpectedDestination(String)
    case payloadTooLarge(Int)
    case malformedPayload
}

public struct LCWValidationContext: Sendable {
    public var now: Date
    public var protocolVersion: Int
    public var accountScope: String?
    public var knownInstallations: Set<String>
    public var localInstallationID: String?

    public init(
        now: Date = Date(),
        protocolVersion: Int = LCWProtocol.currentVersion,
        accountScope: String? = nil,
        knownInstallations: Set<String> = [],
        localInstallationID: String? = nil
    ) {
        self.now = now
        self.protocolVersion = protocolVersion
        self.accountScope = accountScope
        self.knownInstallations = knownInstallations
        self.localInstallationID = localInstallationID
    }
}

extension LCWEnvelope {
    static let pairingHandshakeTypes: Set<LCWMessageType> = [
        .pairingRequest, .pairingChallenge, .pairingResponse,
        .pairingApproved, .pairingRejected, .pairingCancelled,
    ]

    /// Refuses messages this build cannot trust. Identity, scope and expiry are
    /// checked before any handler sees the payload.
    public func validate(_ context: LCWValidationContext) throws {
        guard protocolVersion >= LCWProtocol.minimumSupportedVersion,
              protocolVersion <= context.protocolVersion else {
            throw LCWValidationError.unsupportedProtocolVersion(protocolVersion)
        }
        if let expiresAt, expiresAt <= context.now {
            throw LCWValidationError.expired
        }
        if let destinationInstallationID,
           let local = context.localInstallationID,
           destinationInstallationID != local {
            throw LCWValidationError.unexpectedDestination(destinationInstallationID)
        }
        // Pairing handshake messages travel before either side knows the other
        // installation or the account scope; the code is what proves intent.
        if !Self.pairingHandshakeTypes.contains(type) {
            if let known = context.accountScope, !known.isEmpty {
                guard let scope = accountScope, !scope.isEmpty else {
                    throw LCWValidationError.accountMismatch
                }
                guard scope == known else {
                    throw LCWValidationError.accountMismatch
                }
            }
            if !context.knownInstallations.isEmpty,
               !context.knownInstallations.contains(originInstallationID) {
                throw LCWValidationError.unknownOrigin(originInstallationID)
            }
        }
        guard payload.count <= LCWProtocol.maximumMessageBytes else {
            throw LCWValidationError.payloadTooLarge(payload.count)
        }
    }
}

public enum LCWCodec {
    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }

    /// Envelope → WatchConnectivity dictionary.
    public static func dictionary(for envelope: LCWEnvelope) throws -> [String: Any] {
        let data = try encode(envelope)
        guard data.count <= LCWProtocol.maximumMessageBytes else {
            throw LCWValidationError.payloadTooLarge(data.count)
        }
        return [LCWProtocol.envelopeKey: data]
    }

    public static func envelope(from dictionary: [String: Any]) throws -> LCWEnvelope {
        guard let data = dictionary[LCWProtocol.envelopeKey] as? Data else {
            throw LCWValidationError.malformedPayload
        }
        return try decode(LCWEnvelope.self, from: data)
    }
}

/// Guards against replay of a message id.
public struct LCWReplayGuard: Sendable {
    private var seen: [String: Date] = [:]
    private let capacity: Int
    private let retention: TimeInterval

    public init(capacity: Int = 512, retention: TimeInterval = 600) {
        self.capacity = capacity
        self.retention = retention
    }

    /// True the first time an id is seen, false for a repeat.
    public mutating func accept(_ messageID: String, at date: Date = Date()) -> Bool {
        prune(at: date)
        if seen[messageID] != nil { return false }
        seen[messageID] = date
        if seen.count > capacity {
            let cutoff = date.addingTimeInterval(-retention)
            seen = seen.filter { $0.value > cutoff }
            while seen.count > capacity, let oldest = seen.min(by: { $0.value < $1.value }) {
                seen.removeValue(forKey: oldest.key)
            }
        }
        return true
    }

    public mutating func prune(at date: Date = Date()) {
        let cutoff = date.addingTimeInterval(-retention)
        seen = seen.filter { $0.value > cutoff }
    }
}

/// Tracks the last revision seen per topic so an older state can never replace
/// a newer one.
public struct LCWRevisionGate: Sendable {
    private var revisions: [String: Int64] = [:]

    public init() {}

    /// True when `revision` is newer than what was accepted for `topic`.
    public mutating func accept(topic: String, revision: Int64) -> Bool {
        if let current = revisions[topic], revision <= current { return false }
        revisions[topic] = revision
        return true
    }

    public func current(topic: String) -> Int64 { revisions[topic] ?? 0 }

    public mutating func reset() { revisions.removeAll() }
}
