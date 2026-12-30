import Foundation

struct PKEntitlement: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let accountID: String
    let planID: String
    let source: String
    let licenseKeyID: String?
    let redemptionID: String?
    let activatedAt: Date
    let expiresAt: Date?
    let isLifetime: Bool
    let revokedAt: Date?
    let revocationReason: String?
    let metadata: [String: PKJSONValue]?

    enum CodingKeys: String, CodingKey {
        case id, source
        case accountID = "account_id"
        case planID = "plan_id"
        case licenseKeyID = "license_key_id"
        case redemptionID = "redemption_id"
        case activatedAt = "activated_at"
        case expiresAt = "expires_at"
        case isLifetime = "is_lifetime"
        case revokedAt = "revoked_at"
        case revocationReason = "revocation_reason"
        case metadata
    }

    func status(at date: Date = Date()) -> PKPlanStatus {
        if revokedAt != nil { return .revoked }
        if isLifetime { return .active }
        guard let expiresAt else { return .revoked }
        return expiresAt > date ? .active : .expired
    }

    func isActive(at date: Date = Date()) -> Bool {
        status(at: date) == .active
    }

    var maskedKeyReference: String? {
        if case .string(let value) = metadata?["masked_key"] { return value }
        return nil
    }
}

struct PKRedemptionRecord: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let planID: String
    let maskedKey: String
    let redeemedAt: Date
    let entitlementID: String?

    enum CodingKeys: String, CodingKey {
        case id
        case planID = "plan_id"
        case maskedKey = "masked_key"
        case redeemedAt = "redeemed_at"
        case entitlementID = "entitlement_id"
    }
}

struct PKMembershipEvent: Codable, Hashable, Identifiable, Sendable {
    let id: String?
    let entitlementID: String?
    let eventType: String
    let payload: [String: PKJSONValue]?
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, payload
        case entitlementID = "entitlement_id"
        case eventType = "event_type"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? c.decode(String.self, forKey: .id) {
            self.id = value
        } else if let intValue = try? c.decode(Int64.self, forKey: .id) {
            self.id = String(intValue)
        } else {
            self.id = nil
        }
        self.entitlementID = try c.decodeIfPresent(String.self, forKey: .entitlementID)
        self.eventType = try c.decodeIfPresent(String.self, forKey: .eventType) ?? "event"
        self.payload = try c.decodeIfPresent([String: PKJSONValue].self, forKey: .payload)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}

/// Account entitlement state returned by `pk-get-entitlements`.
struct PKEntitlementStateResponse: Codable, Sendable {
    let accountID: String
    let serverTime: Date?
    let current: PKCurrentMembership?
    let isFree: Bool?
    let freePlan: PKPlan?
    let entitlements: [PKEntitlement]?
    let history: [PKRedemptionRecord]?
    let events: [PKMembershipEvent]?
    let snapshot: PKSignedSnapshot?

    enum CodingKeys: String, CodingKey {
        case current, entitlements, history, events, snapshot
        case accountID = "account_id"
        case serverTime = "server_time"
        case isFree = "is_free"
        case freePlan = "free_plan"
    }
}

struct PKCurrentMembership: Codable, Sendable {
    let entitlement: PKEntitlement
    let plan: PKPlan
    let features: [PKFeature]
}

struct PKSignedSnapshot: Codable, Hashable, Sendable {
    let payload: String
    let signature: String
}

struct PKOfflineSnapshotPayload: Codable, Sendable {
    let v: Int
    let accountID: String
    let planID: String
    let planName: String
    let planIcon: String
    let planColor: String
    let features: [String]
    let issuedAt: Int
    let expiresAt: Int?
    let isLifetime: Bool
    let offlineValidUntil: Int
    let version: Int

    enum CodingKeys: String, CodingKey {
        case v, features, version
        case accountID = "account_id"
        case planID = "plan_id"
        case planName = "plan_name"
        case planIcon = "plan_icon"
        case planColor = "plan_color"
        case issuedAt = "issued_at"
        case expiresAt = "expires_at"
        case isLifetime = "is_lifetime"
        case offlineValidUntil = "offline_valid_until"
    }
}
