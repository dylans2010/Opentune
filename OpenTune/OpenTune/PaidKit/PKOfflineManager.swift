import CryptoKit
import Foundation

enum PKOfflineError: LocalizedError, Equatable, Sendable {
    case invalidSignature
    case malformedPayload
    case accountMismatch
    case expired
    case outsideOfflineWindow
    case notYetValid

    var errorDescription: String? {
        switch self {
        case .invalidSignature: return "The cached membership could not be verified."
        case .malformedPayload: return "The cached membership is damaged."
        case .accountMismatch: return "The cached membership belongs to another account."
        case .expired: return "The cached membership has expired."
        case .outsideOfflineWindow: return "The offline membership window has ended. Connect to the internet to refresh."
        case .notYetValid: return "The cached membership is not valid yet."
        }
    }
}

/// Verifies server-signed entitlement snapshots with the trusted Ed25519
/// public key. A local flag or editable JSON boolean is never trusted.
struct PKOfflineManager: Sendable {
    let publicKeyRaw: Data
    private let decoder = PKCoders.makeDecoder()

    init(publicKeyRaw: Data = PKConfiguration.shared.snapshotPublicKey) {
        self.publicKeyRaw = publicKeyRaw
    }

    func verify(snapshot: PKSignedSnapshot, accountID: String, now: Date = Date()) throws -> PKOfflineSnapshotPayload {
        guard let payloadData = Self.base64URLDecode(snapshot.payload),
              let signature = Self.base64URLDecode(snapshot.signature),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyRaw) else {
            throw PKOfflineError.malformedPayload
        }
        guard key.isValidSignature(signature, for: payloadData) else {
            throw PKOfflineError.invalidSignature
        }
        guard let payload = try? decoder.decode(PKOfflineSnapshotPayload.self, from: payloadData) else {
            throw PKOfflineError.malformedPayload
        }
        guard payload.v == PKConstants.snapshotVersion else { throw PKOfflineError.malformedPayload }
        guard payload.accountID == accountID else { throw PKOfflineError.accountMismatch }
        let nowSeconds = Int(now.timeIntervalSince1970)
        guard nowSeconds <= payload.offlineValidUntil else { throw PKOfflineError.outsideOfflineWindow }
        guard payload.issuedAt <= nowSeconds + 300 else { throw PKOfflineError.notYetValid }
        if !payload.isLifetime {
            guard let expiresAt = payload.expiresAt else { throw PKOfflineError.malformedPayload }
            guard expiresAt > nowSeconds else { throw PKOfflineError.expired }
        }
        return payload
    }

    static func base64URLDecode(_ value: String) -> Data? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { base64.append(String(repeating: "=", count: 4 - remainder)) }
        return Data(base64Encoded: base64)
    }
}
