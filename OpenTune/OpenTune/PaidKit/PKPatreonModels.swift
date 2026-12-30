import Foundation

/// Patreon membership state returned by `pk-patreon-link`. Dates stay as ISO
/// strings so decoding does not depend on fractional-second formatting.
struct PKPatreonStatus: Decodable, Equatable, Sendable {
    let configured: Bool
    let campaignConfigured: Bool?
    let creatorUrl: String?
    let connected: Bool
    let status: String
    let patreonUserId: String?
    let linkedAt: String?
    let lastVerifiedAt: String?
    let verificationStatus: String?
    let membership: PKPatreonMembership?

    enum CodingKeys: String, CodingKey {
        case configured, connected, status, membership
        case campaignConfigured = "campaign_configured"
        case creatorUrl = "creator_url"
        case patreonUserId = "patreon_user_id"
        case linkedAt = "linked_at"
        case lastVerifiedAt = "last_verified_at"
        case verificationStatus = "verification_status"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configured = try c.decodeIfPresent(Bool.self, forKey: .configured) ?? false
        campaignConfigured = try c.decodeIfPresent(Bool.self, forKey: .campaignConfigured)
        creatorUrl = try c.decodeIfPresent(String.self, forKey: .creatorUrl)
        connected = try c.decodeIfPresent(Bool.self, forKey: .connected) ?? false
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "not_connected"
        patreonUserId = try c.decodeIfPresent(String.self, forKey: .patreonUserId)
        linkedAt = try c.decodeIfPresent(String.self, forKey: .linkedAt)
        lastVerifiedAt = try c.decodeIfPresent(String.self, forKey: .lastVerifiedAt)
        verificationStatus = try c.decodeIfPresent(String.self, forKey: .verificationStatus)
        membership = try c.decodeIfPresent(PKPatreonMembership.self, forKey: .membership)
    }

    var isLinked: Bool { patreonUserId != nil }

    var needsReauthorization: Bool { status == "reauthorization_required" }

    /// Plan identifier only when Patreon verification is current.
    var verifiedPlanID: String? {
        guard status == "active" else { return nil }
        return membership?.mappedPlanId
    }

    var lastVerifiedDate: Date? { PKPatreonDateParser.date(from: lastVerifiedAt) }

    var linkedDate: Date? { PKPatreonDateParser.date(from: linkedAt) }

    /// Clear status text for each server-verified state.
    var statusLabel: String {
        switch status {
        case "not_connected": return "Not connected"
        case "active": return "Active"
        case "stale": return "Verification out of date"
        case "pending_verification": return "Pending verification"
        case "unknown_tier": return "Tier not mapped"
        case "free_member": return "No paid Patreon membership"
        case "no_membership": return "No membership found"
        case "cancelled": return "Membership cancelled"
        case "declined": return "Payment declined"
        case "reauthorization_required": return "Reconnect needed"
        case "error": return "Could not verify"
        default: return status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

struct PKPatreonMembership: Decodable, Equatable, Sendable {
    let patronStatus: String?
    let lastChargeStatus: String?
    let lastChargeDate: String?
    let nextChargeDate: String?
    let entitledTierIds: [String]?
    let mappedPlanId: String?
    let verificationStatus: String?
    let verificationError: String?
    let verifiedAt: String?

    enum CodingKeys: String, CodingKey {
        case patronStatus = "patron_status"
        case lastChargeStatus = "last_charge_status"
        case lastChargeDate = "last_charge_date"
        case nextChargeDate = "next_charge_date"
        case entitledTierIds = "entitled_tier_ids"
        case mappedPlanId = "mapped_plan_id"
        case verificationStatus = "verification_status"
        case verificationError = "verification_error"
        case verifiedAt = "verified_at"
    }

    var verifiedDate: Date? { PKPatreonDateParser.date(from: verifiedAt) }
    var nextChargeDateValue: Date? { PKPatreonDateParser.date(from: nextChargeDate) }
}

struct PKPatreonConnectResponse: Decodable, Sendable {
    let authorizeUrl: String
    let expiresAt: String?
    let callbackScheme: String?

    enum CodingKeys: String, CodingKey {
        case authorizeUrl = "authorize_url"
        case expiresAt = "expires_at"
        case callbackScheme = "callback_scheme"
    }
}

struct PKPatreonReconcile: Decodable, Equatable, Sendable {
    let status: String?
    let entitlementAction: String?
    let transient: Bool?
    let errorCode: String?

    enum CodingKeys: String, CodingKey {
        case status, transient
        case entitlementAction = "entitlement_action"
        case errorCode = "error_code"
    }
}

struct PKPatreonRefreshEnvelope: Decodable, Sendable {
    let reconcile: PKPatreonReconcile?
}

enum PKPatreonAuthSessionError: Error, Sendable {
    case cancelled
    case failed
}

enum PKPatreonDateParser {
    static func date(from raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}
