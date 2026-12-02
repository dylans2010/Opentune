import CryptoKit
import Foundation
#if canImport(Security)
import Security
#endif

// MARK: - Pairing state

/// The complete lifecycle of one pairing attempt. Both devices move through the
/// same states; the UI reads the state instead of inventing its own booleans.
public enum PairingState: String, Codable, CaseIterable, Sendable {
    case idle
    case discovering
    case deviceDiscovered
    case requestSent
    case awaitingApproval
    case approved
    case authenticating
    case connecting
    case paired
    case connected
    case disconnected
    case reconnecting
    case rejected
    case expired
    case failed
    case cancelled

    public var isTerminal: Bool {
        switch self {
        case .paired, .connected, .rejected, .expired, .failed, .cancelled: return true
        default: return false
        }
    }

    public var isActive: Bool {
        switch self {
        case .requestSent, .awaitingApproval, .approved, .authenticating, .connecting, .reconnecting:
            return true
        default:
            return false
        }
    }

    public var title: String {
        switch self {
        case .idle: return "Not Pairing"
        case .discovering: return "Looking for Devices"
        case .deviceDiscovered: return "Device Found"
        case .requestSent: return "Request Sent"
        case .awaitingApproval: return "Confirm Pairing"
        case .approved: return "Approved"
        case .authenticating: return "Verifying"
        case .connecting: return "Connecting"
        case .paired: return "Paired"
        case .connected: return "Connected"
        case .disconnected: return "Disconnected"
        case .reconnecting: return "Reconnecting"
        case .rejected: return "Unable to Pair"
        case .expired: return "Request Expired"
        case .failed: return "Unable to Pair"
        case .cancelled: return "Pairing Cancelled"
        }
    }
}

public struct PairingSession: Identifiable, Codable, Hashable, Sendable {
    public enum Direction: String, Codable, Hashable, Sendable {
        case incoming
        case outgoing
    }

    public var id: String
    public var peerID: String
    public var peerName: String
    public var platform: SyncDevicePlatform
    public var direction: Direction
    /// Six-digit code shown on both devices. Empty until the responder has
    /// published its ephemeral key.
    public var verificationCode: String
    public var state: PairingState
    public var createdAt: Date
    public var expiresAt: Date
    public var error: String?

    public init(
        id: String,
        peerID: String,
        peerName: String,
        platform: SyncDevicePlatform,
        direction: Direction,
        verificationCode: String = "",
        state: PairingState,
        createdAt: Date = Date(),
        expiresAt: Date = Date().addingTimeInterval(120),
        error: String? = nil
    ) {
        self.id = id
        self.peerID = peerID
        self.peerName = peerName
        self.platform = platform
        self.direction = direction
        self.verificationCode = verificationCode
        self.state = state
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.error = error
    }
}

public enum PairingRegistration: Sendable {
    /// A new request that still needs the user.
    case created(PairingSession)
    /// Same request ID seen again: resend the cached reply, never prompt twice.
    case duplicate(PairingSession)
    /// A different request from a peer that already has one awaiting a decision.
    case busy(existing: PairingSession)
}

/// Pure, deterministic pairing bookkeeping. Keeping this out of the Network
/// code makes the no-duplicate/no-restart rules testable without two devices.
public struct PairingSessionRegistry: Sendable {
    public private(set) var sessions: [String: PairingSession] = [:]
    public private(set) var processedRequestIDs: Set<String> = []
    public private(set) var activeIncomingByPeer: [String: String] = [:]

    public init() {}

    public var activeSessions: [PairingSession] {
        sessions.values
            .filter { !$0.state.isTerminal }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public var pendingIncoming: PairingSession? {
        sessions.values
            .filter { $0.direction == .incoming && $0.state == .awaitingApproval }
            .sorted { $0.createdAt < $1.createdAt }
            .first
    }

    public var pendingOutgoing: PairingSession? {
        sessions.values
            .filter { $0.direction == .outgoing && !$0.state.isTerminal }
            .sorted { $0.createdAt < $1.createdAt }
            .first
    }

    public mutating func beginOutgoing(
        requestID: String,
        peerID: String,
        peerName: String,
        platform: SyncDevicePlatform,
        now: Date = Date()
    ) -> PairingSession {
        if let existing = pendingOutgoing, existing.peerID == peerID {
            return existing
        }
        let session = PairingSession(
            id: requestID,
            peerID: peerID,
            peerName: peerName,
            platform: platform,
            direction: .outgoing,
            state: .requestSent,
            createdAt: now,
            expiresAt: now.addingTimeInterval(120)
        )
        sessions[requestID] = session
        return session
    }

    public mutating func receiveIncoming(
        requestID: String,
        peerID: String,
        peerName: String,
        platform: SyncDevicePlatform,
        code: String,
        now: Date = Date()
    ) -> PairingRegistration {
        if let existing = sessions[requestID] {
            return .duplicate(existing)
        }
        if let activeID = activeIncomingByPeer[peerID], let existing = sessions[activeID], !existing.state.isTerminal {
            return .busy(existing: existing)
        }
        let session = PairingSession(
            id: requestID,
            peerID: peerID,
            peerName: peerName,
            platform: platform,
            direction: .incoming,
            verificationCode: code,
            state: .awaitingApproval,
            createdAt: now,
            expiresAt: now.addingTimeInterval(120)
        )
        sessions[requestID] = session
        activeIncomingByPeer[peerID] = requestID
        return .created(session)
    }

    @discardableResult
    public mutating func transition(
        _ requestID: String,
        to state: PairingState,
        code: String? = nil,
        error: String? = nil
    ) -> PairingSession? {
        guard var session = sessions[requestID] else { return nil }
        guard Self.isLegal(from: session.state, to: state) else { return session }
        session.state = state
        if let code { session.verificationCode = code }
        if let error { session.error = error }
        sessions[requestID] = session
        if state.isTerminal {
            processedRequestIDs.insert(requestID)
            if session.direction == .incoming, activeIncomingByPeer[session.peerID] == requestID {
                activeIncomingByPeer.removeValue(forKey: session.peerID)
            }
        }
        return session
    }

    public mutating func expire(at now: Date = Date()) {
        for session in sessions.values where !session.state.isTerminal && session.expiresAt <= now {
            _ = transition(session.id, to: .expired, error: "The pairing request timed out.")
        }
    }

    public func session(_ requestID: String) -> PairingSession? {
        sessions[requestID]
    }

    public static func isLegal(from: PairingState, to: PairingState) -> Bool {
        if from == to { return true }
        switch (from, to) {
        case (.idle, .discovering),
             (.discovering, .deviceDiscovered),
             (.deviceDiscovered, .requestSent),
             (.requestSent, .awaitingApproval),
             (.requestSent, .rejected),
             (.requestSent, .expired),
             (.requestSent, .failed),
             (.requestSent, .cancelled),
             (.awaitingApproval, .approved),
             (.awaitingApproval, .rejected),
             (.awaitingApproval, .expired),
             (.awaitingApproval, .cancelled),
             (.awaitingApproval, .failed),
             (.approved, .authenticating),
             (.authenticating, .connecting),
             (.authenticating, .failed),
             (.connecting, .paired),
             (.connecting, .failed),
             (.paired, .connected),
             (.connected, .disconnected),
             (.disconnected, .reconnecting),
             (.reconnecting, .connected),
             (.reconnecting, .failed):
            return true
        default:
            return false
        }
    }
}

// MARK: - Cryptography

public enum PairingCryptoError: LocalizedError, Sendable {
    case invalidPublicKey
    case keyAgreementFailed
    case invalidCheckCode
    case decryptionFailed
    case invalidEnvelope

    public var errorDescription: String? {
        switch self {
        case .invalidPublicKey: return "The other device sent an invalid pairing key."
        case .keyAgreementFailed: return "Could not establish a secure pairing channel."
        case .invalidCheckCode: return "The pairing code did not match. The connection may have been tampered with."
        case .decryptionFailed: return "The encrypted sync message could not be opened."
        case .invalidEnvelope: return "The encrypted sync message was malformed."
        }
    }
}

/// Ephemeral X25519 key agreement for pairing, then AES-GCM for the long-lived
/// sync secret. The six-digit code is derived from the same transcript, so a
/// man-in-the-middle produces two different codes on the two screens.
public enum PairingCrypto {
    public static let protocolVersion = 2
    private static let pairingSalt = Data("OpenTune-Pairing-v2".utf8)

    public struct KeyPair: Sendable {
        public let privateKey: Curve25519.KeyAgreement.PrivateKey
        public let publicKey: Data

        public init(privateKey: Curve25519.KeyAgreement.PrivateKey) {
            self.privateKey = privateKey
            self.publicKey = privateKey.publicKey.rawRepresentation
        }
    }

    public static func makeKeyPair() -> KeyPair {
        KeyPair(privateKey: Curve25519.KeyAgreement.PrivateKey())
    }

    public static func sharedSecret(
        privateKey: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKey: Data
    ) throws -> Data {
        do {
            let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey)
            let secret = try privateKey.sharedSecretFromKeyAgreement(with: peer)
            return secret.withUnsafeBytes { Data($0) }
        } catch {
            throw PairingCryptoError.invalidPublicKey
        }
    }

    /// Deterministic transcript binding the request ID and both public keys.
    public static func transcript(
        requestID: String,
        initiatorPublicKey: Data,
        responderPublicKey: Data
    ) -> Data {
        let first = initiatorPublicKey.base64EncodedString()
        let second = responderPublicKey.base64EncodedString()
        let ordered = [first, second].sorted().joined(separator: "|")
        return Data("\(requestID)|\(ordered)".utf8)
    }

    public static func pairingKey(sharedSecret: Data, transcript: Data) -> SymmetricKey {
        let input = SymmetricKey(data: sharedSecret)
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: input,
            salt: transcript,
            info: pairingSalt,
            outputByteCount: 32
        )
    }

    /// 6 digits derived from the pairing key and transcript.
    public static func verificationCode(pairingKey: SymmetricKey, transcript: Data) -> String {
        let keyData = pairingKey.withUnsafeBytes { Data($0) }
        let digest = SHA256.hash(data: transcript + keyData)
        let value = digest.reduce(UInt64(0)) { ($0 &* 16777619) ^ UInt64($1) }
        return String(format: "%06d", Int(value % 1_000_000))
    }

    public static func seal(_ data: Data, key: SymmetricKey, authenticating transcript: Data) throws -> Data {
        let sealed = try AES.GCM.seal(data, using: key, authenticating: transcript)
        guard let combined = sealed.combined else { throw PairingCryptoError.invalidEnvelope }
        return combined
    }

    public static func open(_ combined: Data, key: SymmetricKey, authenticating transcript: Data) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key, authenticating: transcript)
        } catch {
            throw PairingCryptoError.decryptionFailed
        }
    }

    public static func syncKey(sharedSecret: String, purpose: String) -> SymmetricKey {
        let input = SymmetricKey(data: Data(sharedSecret.utf8))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: input,
            salt: Data("OpenTune-Sync-v2".utf8),
            info: Data(purpose.utf8),
            outputByteCount: 32
        )
    }

    public static func sealSync<T: Encodable>(_ value: T, sharedSecret: String, purpose: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        return try seal(data, key: syncKey(sharedSecret: sharedSecret, purpose: purpose), authenticating: Data(purpose.utf8))
    }

    public static func openSync<T: Decodable>(_ type: T.Type, from data: Data, sharedSecret: String, purpose: String) throws -> T {
        let plain = try open(data, key: syncKey(sharedSecret: sharedSecret, purpose: purpose), authenticating: Data(purpose.utf8))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: plain)
    }
}

// MARK: - Secret storage

public protocol SyncSecretStore: Sendable {
    func secret(for deviceID: String) -> String?
    func setSecret(_ secret: String?, for deviceID: String)
}

public final class InMemorySyncSecretStore: SyncSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    public init() {}

    public func secret(for deviceID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return values[deviceID]
    }

    public func setSecret(_ secret: String?, for deviceID: String) {
        lock.lock()
        defer { lock.unlock() }
        if let secret, !secret.isEmpty {
            values[deviceID] = secret
        } else {
            values.removeValue(forKey: deviceID)
        }
    }
}

/// Long-lived sync secrets live in the Keychain, not in paired-devices.json.
public final class KeychainSyncSecretStore: SyncSecretStore, @unchecked Sendable {
    private let service: String

    public init(service: String = "com.opentune.sync") {
        self.service = service
    }

    public func secret(for deviceID: String) -> String? {
        #if canImport(Security)
        var query = baseQuery(deviceID: deviceID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
        #else
        return nil
        #endif
    }

    public func setSecret(_ secret: String?, for deviceID: String) {
        #if canImport(Security)
        let query = baseQuery(deviceID: deviceID)
        guard let secret, !secret.isEmpty, let data = secret.data(using: .utf8) else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(insert as CFDictionary, nil)
        }
        #endif
    }

    #if canImport(Security)
    private func baseQuery(deviceID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: deviceID,
        ]
    }
    #endif
}

// MARK: - Wire helpers

public enum SyncWireError: LocalizedError, Sendable {
    case incompatibleProtocol(Int)
    case missingSecret(String)

    public var errorDescription: String? {
        switch self {
        case .incompatibleProtocol(let version):
            return "This device uses sync protocol \(version); update both apps to pair."
        case .missingSecret(let id):
            return "No stored key for device \(id). Pair the devices again."
        }
    }
}
