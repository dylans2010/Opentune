import CryptoKit
import Foundation

/// Cryptographic helpers for application-level pairing. All of them use
/// system primitives; nothing here invents a cipher.
public enum LCWSecurity {
    public static func randomHex(byteCount: Int = 32) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255)
        }
        // SecRandomCopyBytes is unavailable in the shared test package on
        // macOS; SystemRandomNumberGenerator is backed by the same CSPRNG.
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Six-digit code shown on both devices.
    public static func confirmationCode() -> String {
        let value = UInt32.random(in: 0...999_999)
        return String(format: "%06u", value)
    }

    /// Constant-time comparison for codes and digests.
    public static func secureEquals(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        guard left.count == right.count else { return false }
        var difference: UInt8 = 0
        for index in left.indices {
            difference |= left[index] ^ right[index]
        }
        return difference == 0
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    /// Stable, non-reversible account reference. The watch never stores the raw
    /// Listenify user id.
    public static func accountScope(forAccountIdentifier identifier: String, salt: String) -> String {
        sha256Hex("\(salt)|\(identifier)")
    }

    /// HMAC over the session nonce proves the peer holds the shared secret
    /// without sending it.
    public static func sessionProof(secret: Data, nonce: String, installationID: String) -> String {
        let key = SymmetricKey(data: secret)
        let message = Data("\(nonce)|\(installationID)".utf8)
        return HMAC<SHA256>.authenticationCode(for: message, using: key)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    public static func randomSecret(byteCount: Int = 32) -> Data {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255)
        }
        return Data(bytes)
    }
}

/// A short-lived pairing session. Nothing secret is persisted; the secret stays
/// in memory and in the Keychain after approval.
public struct LCWPairingSession: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var nonce: String
    public var confirmationCode: String
    public var initiatorInstallationID: String
    public var responderInstallationID: String?
    public var accountScope: String?
    public var createdAt: Date
    public var expiresAt: Date
    public var isConfirmed: Bool

    public init(
        id: String = UUID().uuidString,
        nonce: String = LCWSecurity.randomHex(),
        confirmationCode: String = LCWSecurity.confirmationCode(),
        initiatorInstallationID: String,
        responderInstallationID: String? = nil,
        accountScope: String? = nil,
        createdAt: Date = Date(),
        expiresAt: Date = Date().addingTimeInterval(120),
        isConfirmed: Bool = false
    ) {
        self.id = id
        self.nonce = nonce
        self.confirmationCode = confirmationCode
        self.initiatorInstallationID = initiatorInstallationID
        self.responderInstallationID = responderInstallationID
        self.accountScope = accountScope
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.isConfirmed = isConfirmed
    }

    public func isExpired(at date: Date = Date()) -> Bool {
        date >= expiresAt
    }

    /// Checks a confirmation that arrived before the session expired, from the
    /// expected device, with the right code.
    public func confirm(
        code: String,
        responderInstallationID: String,
        accountScope: String?,
        at date: Date = Date()
    ) throws {
        guard !isExpired(at: date) else { throw LCWPairingError.sessionExpired }
        guard let expected = self.responderInstallationID else {
            throw LCWPairingError.sessionNotFound
        }
        guard expected == responderInstallationID else { throw LCWPairingError.confirmationMismatch }
        guard LCWSecurity.secureEquals(code, confirmationCode) else {
            throw LCWPairingError.confirmationMismatch
        }
        if let mine = self.accountScope, let theirs = accountScope, !mine.isEmpty, !theirs.isEmpty, mine != theirs {
            throw LCWPairingError.accountMismatch
        }
    }
}
