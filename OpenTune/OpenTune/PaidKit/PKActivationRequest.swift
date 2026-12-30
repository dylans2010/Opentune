import Foundation

struct PKActivationRequest: Codable, Sendable {
    let key: String
    let idempotencyKey: String

    init(key: String, idempotencyKey: String = UUID().uuidString) {
        self.key = key
        self.idempotencyKey = idempotencyKey
    }
}

struct PKActivationResponse: Codable, Sendable {
    let idempotent: Bool?
    let entitlement: PKEntitlement
    let plan: PKPlan
    let features: [PKFeature]
    let redemptionID: String?
    let maskedKey: String?
    let redeemedAt: Date?
    let state: PKEntitlementStateResponse?

    enum CodingKeys: String, CodingKey {
        case idempotent, entitlement, plan, features, state
        case redemptionID = "redemption_id"
        case maskedKey = "masked_key"
        case redeemedAt = "redeemed_at"
    }

    var serverActivatedAt: Date { entitlement.activatedAt }
}

enum PKActivationState: Sendable {
    case idle
    case validating
    case success(PKActivationResponse)
    case failure(PKActivationError)

    var isValidating: Bool {
        if case .validating = self { return true }
        return false
    }

    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }

    var error: PKActivationError? {
        if case .failure(let error) = self { return error }
        return nil
    }
}

struct PKActivationValidator: Sendable {
    func normalize(_ raw: String) -> String {
        raw
            .precomposedStringWithCompatibilityMapping
            .uppercased()
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: "−", with: "-")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    func validate(_ raw: String) -> Result<String, PKActivationError> {
        let normalized = normalize(raw)
        guard normalized.count >= 16, normalized.count <= 128 else {
            return .failure(.malformedKey)
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        guard normalized.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return .failure(.malformedKey)
        }
        return .success(normalized)
    }
}
