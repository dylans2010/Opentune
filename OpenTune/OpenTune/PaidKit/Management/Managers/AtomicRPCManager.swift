import Foundation
import Observation

enum AtomicRPCOperation: String, CaseIterable, Identifiable, Sendable {
    case rotateCredential = "pk_rotate_api_credential"
    case revokeCredential = "pk_revoke_api_credential"
    case removeDeviceBinding = "pk_remove_device_binding"
    case revokeKeyCascade = "pk_revoke_key_cascade"
    case revokePlaybackSession = "session revoke"
    case restrictAccount = "account restrict"
    case restoreAccount = "account restore"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rotateCredential: return "Rotate production credential"
        case .revokeCredential: return "Revoke production credential"
        case .removeDeviceBinding: return "Remove device binding"
        case .revokeKeyCascade: return "Revoke key cascade"
        case .revokePlaybackSession: return "Revoke playback session"
        case .restrictAccount: return "Restrict account"
        case .restoreAccount: return "Restore account"
        }
    }

    var detail: String {
        switch self {
        case .rotateCredential: return "Creates a new active version and revokes the old version in one transaction. Owner plus step-up."
        case .revokeCredential: return "Revokes the active generation credential. Existing keys and devices stay valid. Owner plus step-up."
        case .removeDeviceBinding: return "Marks one device slot removed and revokes its active playback leases."
        case .revokeKeyCascade: return "Revokes the key, all active device bindings, license entitlements and playback leases."
        case .revokePlaybackSession: return "Revokes one active playback lease."
        case .restrictAccount: return "Adds an active manual-review restriction for one account."
        case .restoreAccount: return "Restores the active account restriction."
        }
    }

    var requiresStepUp: Bool {
        self == .rotateCredential || self == .revokeCredential
    }

    var minimumRole: String {
        switch self {
        case .rotateCredential, .revokeCredential, .revokeKeyCascade, .restrictAccount, .restoreAccount:
            return "admin"
        case .removeDeviceBinding, .revokePlaybackSession:
            return "support"
        }
    }
}

struct AtomicRPCResult: Identifiable, Sendable {
    let id = UUID()
    let operation: String
    let success: Bool
    let message: String
    let timestamp = Date()
}

@MainActor
@Observable
final class AtomicRPCManager {
    private(set) var isRunning = false
    private(set) var results: [AtomicRPCResult] = []
    var error: String?

    func clearResults() {
        results = []
        error = nil
    }

    @discardableResult
    func execute(
        _ operation: AtomicRPCOperation,
        accountId: String = "",
        targetId: String = "",
        reason: String = "",
        restrictionType: String = "manual_review",
        stepUpToken: String? = nil,
        client: AdminAPIClient
    ) async -> AtomicRPCResult {
        isRunning = true
        error = nil
        defer { isRunning = false }
        let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = targetId.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let message: String
            switch operation {
            case .rotateCredential:
                guard operation.requiresStepUp, let stepUpToken else { throw AdminAPIError.notSignedIn }
                let response: CredentialMutationResponse = try await client.post(
                    "/admin/generation-credentials/production/rotate",
                    body: ["reason": trimmedReason.isEmpty ? "scheduled_rotation" : trimmedReason],
                    idempotencyKey: UUID().uuidString,
                    stepUpToken: stepUpToken
                )
                message = "Credential rotated to version \(response.credential?.version ?? 0). Copy the one-time secret from the Credential Registry screen."
            case .revokeCredential:
                guard operation.requiresStepUp, let stepUpToken else { throw AdminAPIError.notSignedIn }
                let _: CredentialMutationResponse = try await client.post(
                    "/admin/generation-credentials/production/revoke",
                    body: ["reason": trimmedReason.isEmpty ? "revoked_by_operator" : trimmedReason],
                    idempotencyKey: UUID().uuidString,
                    stepUpToken: stepUpToken
                )
                message = "Production generation credential revoked."
            case .removeDeviceBinding:
                guard !account.isEmpty, !target.isEmpty else { throw AdminAPIError.invalidURL }
                let response: DeviceActionResponse = try await client.post(
                    "/admin/members/\(account.adminPathEncoded)/devices/\(target.adminPathEncoded)/remove",
                    body: ["reason": trimmedReason.isEmpty ? "removed_by_admin" : trimmedReason],
                    idempotencyKey: UUID().uuidString
                )
                message = "Device binding removed. \(response.sessionsRevoked ?? 0) playback sessions revoked."
            case .revokeKeyCascade:
                guard !target.isEmpty else { throw AdminAPIError.invalidURL }
                let _: AdminSimpleResponse = try await client.post(
                    "/admin/keys/\(target.adminPathEncoded)/revoke",
                    body: ["reason": trimmedReason.isEmpty ? "revoked_by_admin" : trimmedReason],
                    idempotencyKey: UUID().uuidString
                )
                message = "Key cascade revoke completed for \(AdminFormat.short(target))."
            case .revokePlaybackSession:
                guard !target.isEmpty else { throw AdminAPIError.invalidURL }
                let _: AdminSimpleResponse = try await client.post(
                    "/admin/security/sessions/\(target.adminPathEncoded)/revoke",
                    body: ["reason": trimmedReason.isEmpty ? "revoked_by_admin" : trimmedReason],
                    idempotencyKey: UUID().uuidString
                )
                message = "Playback session revoked."
            case .restrictAccount:
                guard !account.isEmpty, !trimmedReason.isEmpty else { throw AdminAPIError.invalidURL }
                let _: RestrictionActionResponse = try await client.post(
                    "/admin/security/accounts/\(account.adminPathEncoded)/restrict",
                    body: ["reason": trimmedReason, "restrictionType": restrictionType.isEmpty ? "manual_review" : restrictionType],
                    idempotencyKey: UUID().uuidString
                )
                message = "Account restricted."
            case .restoreAccount:
                guard !account.isEmpty, !trimmedReason.isEmpty else { throw AdminAPIError.invalidURL }
                let _: RestrictionActionResponse = try await client.post(
                    "/admin/security/accounts/\(account.adminPathEncoded)/restore",
                    body: ["reason": trimmedReason],
                    idempotencyKey: UUID().uuidString
                )
                message = "Account restriction restored."
            }
            let result = AtomicRPCResult(operation: operation.rawValue, success: true, message: message)
            results.insert(result, at: 0)
            return result
        } catch {
            let text = error.localizedDescription
            self.error = text
            let result = AtomicRPCResult(operation: operation.rawValue, success: false, message: text)
            results.insert(result, at: 0)
            return result
        }
    }
}

extension String {
    /// Percent-encode a value for one URL path segment. Account IDs contain
    /// characters such as `|` that must be escaped before a request is built.
    var adminPathEncoded: String {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}
