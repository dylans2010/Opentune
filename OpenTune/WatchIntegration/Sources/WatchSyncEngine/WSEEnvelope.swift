import Foundation

/// Message types carried by `WSEEnvelope`.
public enum WSEMessageType: String, Codable, Sendable, CaseIterable {
    // Session and capabilities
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
    case pairingRevoked
    // Device relationship
    case authorizationGrant
    case deviceRegistration
    case deviceRemoval
    // Snapshot bootstrap
    case snapshotManifest
    case snapshotRequest
    case snapshotAck
    // Paged library bootstrap (play first, sync later)
    case libraryPage
    case libraryPageAck
    // Incremental sync
    case deltaBatch
    case deltaAck
    case mutationBatch
    case mutationAck
    // Transfers
    case fileOffer
    case receipt
    // Replaceable state
    case stateReport
    case settingsUpdate

    public var isPairingHandshake: Bool {
        switch self {
        case .pairingRequest, .pairingChallenge, .pairingResponse, .pairingApproved, .pairingRejected, .pairingRevoked:
            return true
        default:
            return false
        }
    }
}

public struct WSEEnvelope: Codable, Sendable, Equatable {
    public var messageID: String
    public var protocolVersion: Int
    public var type: WSEMessageType
    public var originDeviceID: String
    public var destinationDeviceID: String?
    public var accountScope: String?
    public var sentAt: Date
    public var expiresAt: Date?
    public var requiresAcknowledgement: Bool
    public var correlationID: String?
    public var payload: Data
    public var rejectReason: String?

    public init(
        messageID: String = UUID().uuidString,
        protocolVersion: Int = WSEConstants.protocolVersion,
        type: WSEMessageType,
        originDeviceID: String,
        destinationDeviceID: String? = nil,
        accountScope: String? = nil,
        sentAt: Date = Date(),
        expiresAt: Date? = nil,
        requiresAcknowledgement: Bool = false,
        correlationID: String? = nil,
        payload: Data = Data(),
        rejectReason: String? = nil
    ) {
        self.messageID = messageID
        self.protocolVersion = protocolVersion
        self.type = type
        self.originDeviceID = originDeviceID
        self.destinationDeviceID = destinationDeviceID
        self.accountScope = accountScope
        self.sentAt = sentAt
        self.expiresAt = expiresAt
        self.requiresAcknowledgement = requiresAcknowledgement
        self.correlationID = correlationID
        self.payload = payload
        self.rejectReason = rejectReason
    }

    public init<T: Encodable>(
        type: WSEMessageType,
        originDeviceID: String,
        destinationDeviceID: String? = nil,
        accountScope: String? = nil,
        expiresAt: Date? = nil,
        requiresAcknowledgement: Bool = false,
        correlationID: String? = nil,
        rejectReason: String? = nil,
        body: T
    ) throws {
        self.init(
            type: type,
            originDeviceID: originDeviceID,
            destinationDeviceID: destinationDeviceID,
            accountScope: accountScope,
            expiresAt: expiresAt,
            requiresAcknowledgement: requiresAcknowledgement,
            correlationID: correlationID,
            payload: try WSECodec.encode(body),
            rejectReason: rejectReason
        )
    }

    public func decodePayload<T: Decodable>(_ type: T.Type) throws -> T {
        try WSECodec.decode(type, from: payload)
    }
}

public struct WSEValidationContext: Sendable {
    public var now: Date
    public var protocolVersion: Int
    public var accountScope: String?
    public var knownDeviceIDs: Set<String>
    public var localDeviceID: String?

    public init(
        now: Date = Date(),
        protocolVersion: Int = WSEConstants.protocolVersion,
        accountScope: String? = nil,
        knownDeviceIDs: Set<String> = [],
        localDeviceID: String? = nil
    ) {
        self.now = now
        self.protocolVersion = protocolVersion
        self.accountScope = accountScope
        self.knownDeviceIDs = knownDeviceIDs
        self.localDeviceID = localDeviceID
    }
}

extension WSEEnvelope {
    /// Refuses envelopes this build cannot trust. Pairing handshake messages
    /// are exempt from the known-device and account checks because the code is
    /// what proves intent.
    public func validate(_ context: WSEValidationContext) throws {
        guard protocolVersion >= WSEConstants.minimumSupportedProtocolVersion,
              protocolVersion <= context.protocolVersion else {
            throw WSEError.unsupportedProtocolVersion(protocolVersion)
        }
        if let expiresAt, expiresAt <= context.now {
            throw WSEError.expired
        }
        if let destinationDeviceID, let local = context.localDeviceID, destinationDeviceID != local {
            throw WSEError.unexpectedDestination(destinationDeviceID)
        }
        if !type.isPairingHandshake {
            if let known = context.accountScope, !known.isEmpty {
                guard let scope = accountScope, !scope.isEmpty, scope == known else {
                    throw WSEError.accountMismatch
                }
            }
            if !context.knownDeviceIDs.isEmpty, !context.knownDeviceIDs.contains(originDeviceID) {
                throw WSEError.unknownDevice(originDeviceID)
            }
        }
        guard payload.count <= WSEConstants.maximumMessageBytes else {
            throw WSEError.payloadTooLarge(payload.count)
        }
    }
}

public enum WSECodec {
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

    public static func dictionary(for envelope: WSEEnvelope) throws -> [String: Any] {
        let data = try encode(envelope)
        guard data.count <= WSEConstants.maximumMessageBytes else {
            throw WSEError.payloadTooLarge(data.count)
        }
        return [WSEConstants.envelopeKey: data]
    }

    public static func envelope(from dictionary: [String: Any]) throws -> WSEEnvelope {
        guard let data = dictionary[WSEConstants.envelopeKey] as? Data else {
            throw WSEError.malformedEnvelope
        }
        do {
            return try decode(WSEEnvelope.self, from: data)
        } catch {
            throw WSEError.malformedEnvelope
        }
    }
}

/// Rejects a repeated message id within the retention window.
public struct WSEReplayGuard: Sendable {
    private var seen: [String: Date] = [:]
    private let capacity: Int
    private let retention: TimeInterval

    public init(capacity: Int = 1_024, retention: TimeInterval = 900) {
        self.capacity = capacity
        self.retention = retention
    }

    public mutating func accept(_ messageID: String, at date: Date = Date()) -> Bool {
        prune(at: date)
        if seen[messageID] != nil { return false }
        seen[messageID] = date
        if seen.count > capacity {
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
