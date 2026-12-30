import Foundation

// MARK: - Dynamic JSON

enum AdminJSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: AdminJSONValue])
    case array([AdminJSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([String: AdminJSONValue].self) { self = .object(value) }
        else if let value = try? container.decode([AdminJSONValue].self) { self = .array(value) }
        else { self = .null }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var displayText: String {
        switch self {
        case .string(let value): return value
        case .number(let value): return value.rounded() == value ? String(Int(value)) : String(value)
        case .bool(let value): return value ? "Yes" : "No"
        case .null: return "—"
        case .array, .object:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(self),
                  let string = String(data: data, encoding: .utf8) else { return "—" }
            return string
        }
    }
}

// MARK: - Overview

struct AdminOverviewResponse: Decodable, Sendable {
    let ok: Bool?
    let actorRole: String?
    let stats: Stats?
    struct Stats: Decodable, Sendable {
        let total: Int?
        let available: Int?
        let redeemed: Int?
        let revoked: Int?
        let expired: Int?
        let disabled: Int?
        let activeDevices: Int?
        let activeMemberships: Int?
    }
}

struct AdminSimpleResponse: Decodable, Sendable {
    let ok: Bool?
    let message: String?
}

// MARK: - Device limits

struct AdminPlan: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let isEnabled: Bool?
    let isPublic: Bool?
    let isFree: Bool?
    let displayPriority: Int?
    let maxDevices: Int?
    let metadata: AdminJSONValue?
    let devicePolicy: DevicePolicy?
    let activeBindings: Int?

    var isFreePlan: Bool { isFree == true || id == "free" || (maxDevices ?? 0) == 0 }
    var limitText: String {
        if isFreePlan { return "No paid key required" }
        let limit = maxDevices ?? devicePolicy?.maxActiveRedeemedDevices ?? 0
        return "\(limit) activated device\(limit == 1 ? "" : "s")"
    }
}

struct DevicePolicy: Decodable, Sendable {
    let maxActiveRedeemedDevices: Int?
    let unit: String?
    let requiresKeyRedemption: Bool?
    let display: String?
}

struct AdminPolicyConfig: Decodable, Identifiable, Sendable {
    let key: String
    let value: AdminJSONValue
    var id: String { key }
}

struct DeviceLimitsResponse: Decodable, Sendable {
    let ok: Bool?
    let plans: [AdminPlan]?
    let config: [AdminPolicyConfig]?
}

// MARK: - Credential registry

struct AdminCredential: Decodable, Identifiable, Sendable {
    let id: String
    let keyId: String?
    let version: Int?
    let status: String?
    let environment: String?
    let scopes: [String]?
    let createdAt: String?
    let rotatedFrom: String?
    let revokedAt: String?
    let revokedReason: String?
    let lastUsedAt: String?
}

struct CredentialRegistryResponse: Decodable, Sendable {
    let ok: Bool?
    let name: String?
    let configured: Bool?
    let active: AdminCredential?
    let history: [AdminCredential]?
}

struct CredentialMutationResponse: Decodable, Sendable {
    let ok: Bool?
    let credential: AdminCredential?
    let secret: String?
    let warning: String?
    let note: String?
}

// MARK: - Idempotency

struct IdempotencyRecord: Decodable, Identifiable, Sendable {
    let scope: String
    let actorKey: String
    let idempotencyKey: String
    let requestHash: String?
    let status: String?
    let statusCode: Int?
    let createdAt: String?
    let expiresAt: String?
    var id: String { "\(scope)|\(actorKey)|\(idempotencyKey)" }
}

struct IdempotencyResponse: Decodable, Sendable {
    let ok: Bool?
    let records: [IdempotencyRecord]?
    let total: Int?
}

// MARK: - Devices

struct DeviceRegistration: Decodable, Identifiable, Sendable {
    let deviceId: String
    let accountId: String?
    let platform: String?
    let deviceName: String?
    let installationPublicKey: String?
    let status: String?
    let registeredAt: String?
    let lastSeenAt: String?
    var id: String { deviceId }
}

struct DeviceChallenge: Decodable, Identifiable, Sendable {
    let id: String
    let accountId: String?
    let deviceId: String?
    let purpose: String?
    let expiresAt: String?
    let consumedAt: String?
    let createdAt: String?
}

struct DeviceBinding: Decodable, Identifiable, Sendable {
    let id: String
    let accountId: String?
    let licenseKeyId: String?
    let entitlementId: String?
    let deviceId: String?
    let deviceName: String?
    let platform: String?
    let status: String?
    let activatedAt: String?
    let lastVerifiedAt: String?
    let removedAt: String?
    let removalReason: String?
}

struct DeviceRegistryResponse: Decodable, Sendable {
    let ok: Bool?
    let registrations: [DeviceRegistration]?
    let registrationsTotal: Int?
    let challenges: [DeviceChallenge]?
    let challengesTotal: Int?
    let bindings: [DeviceBinding]?
    let bindingsTotal: Int?
}

struct DeviceActionResponse: Decodable, Sendable {
    let ok: Bool?
    let id: String?
    let status: String?
    let already: Bool?
    let sessionsRevoked: Int?
}

// MARK: - Fulfillments

struct Fulfillment: Decodable, Identifiable, Sendable {
    let id: String
    let accountId: String?
    let source: String?
    let sourceRef: String?
    let planId: String?
    let status: String?
    let licenseKeyId: String?
    let issuedAt: String?
    let lastErrorCode: String?
    let createdAt: String?
    let updatedAt: String?
}

struct FulfillmentListResponse: Decodable, Sendable {
    let ok: Bool?
    let fulfillments: [Fulfillment]?
    let total: Int?
}

struct FulfillmentDetailResponse: Decodable, Sendable {
    let ok: Bool?
    let fulfillment: Fulfillment?
    let deviceBindings: [DeviceBinding]?
}

struct IssuedKeyPayload: Decodable, Sendable {
    let id: String?
    let key: String?
    let maskedKey: String?
}

struct FulfillmentActionResponse: Decodable, Sendable {
    let ok: Bool?
    let alreadyIssued: Bool?
    let status: String?
    let licenseKeyId: String?
    let key: IssuedKeyPayload?
    let planId: String?
    let warning: String?
    let message: String?
    let reconcile: ReconcilePayload?

    struct ReconcilePayload: Decodable, Sendable {
        let status: String?
        let entitlementAction: String?
        let transient: Bool?
        let errorCode: String?
    }
}

// MARK: - Replacement challenges

struct ReplacementChallenge: Decodable, Identifiable, Sendable {
    let id: String
    let accountId: String?
    let deviceId: String?
    let oldKeyId: String?
    let oldEntitlementId: String?
    let oldVersion: Int?
    let expiresAt: String?
    let consumedAt: String?
    let createdAt: String?
}

struct ReplacementChallengesResponse: Decodable, Sendable {
    let ok: Bool?
    let challenges: [ReplacementChallenge]?
    let total: Int?
}

// MARK: - Security events

struct SecurityEvent: Decodable, Identifiable, Sendable {
    let id: Int
    let accountId: String?
    let eventType: String?
    let severity: String?
    let deviceId: String?
    let licenseKeyId: String?
    let actor: String?
    let details: AdminJSONValue?
    let reviewStatus: String?
    let policyVersion: String?
    let createdAt: String?
}

struct SecurityEventsResponse: Decodable, Sendable {
    let ok: Bool?
    let events: [SecurityEvent]?
    let total: Int?
}

struct SecurityEventReviewResponse: Decodable, Sendable {
    let ok: Bool?
    let event: SecurityEvent?
}

// MARK: - Restrictions

struct AccountRestriction: Decodable, Identifiable, Sendable {
    let id: String
    let accountId: String?
    let restrictionType: String?
    let reason: String?
    let status: String?
    let createdAt: String?
    let restoredAt: String?
    let restoreReason: String?
}

struct RestrictionsResponse: Decodable, Sendable {
    let ok: Bool?
    let restrictions: [AccountRestriction]?
    let total: Int?
}

struct RestrictionActionResponse: Decodable, Sendable {
    let ok: Bool?
    let restriction: AccountRestriction?
}

// MARK: - Playback sessions

struct PlaybackSession: Decodable, Identifiable, Sendable {
    let id: String
    let accountId: String?
    let deviceId: String?
    let entitlementId: String?
    let status: String?
    let acquiredAt: String?
    let refreshedAt: String?
    let expiresAt: String?
    let releasedAt: String?
    let metadata: AdminJSONValue?
}

struct PlaybackSessionsResponse: Decodable, Sendable {
    let ok: Bool?
    let sessions: [PlaybackSession]?
    let total: Int?
}

// MARK: - Jobs

struct AdminJob: Decodable, Identifiable, Sendable {
    let id: String
    let actorUserId: String?
    let action: String?
    let status: String?
    let total: Int?
    let completed: Int?
    let results: AdminJSONValue?
    let createdAt: String?
    let updatedAt: String?
}

struct JobsResponse: Decodable, Sendable {
    let ok: Bool?
    let jobs: [AdminJob]?
    let total: Int?
}

struct JobDetailResponse: Decodable, Sendable {
    let ok: Bool?
    let job: AdminJob?
}

// MARK: - Formatting helpers

enum AdminFormat {
    static func date(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "—" }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = parser.date(from: value)
        if date == nil {
            parser.formatOptions = [.withInternetDateTime]
            date = parser.date(from: value)
        }
        guard let date else { return value }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    static func short(_ value: String?, limit: Int = 12) -> String {
        guard let value, !value.isEmpty else { return "—" }
        return value.count > limit ? "\(value.prefix(limit))…" : value
    }
}
