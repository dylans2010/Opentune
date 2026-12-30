import Foundation

enum PKError: LocalizedError, Sendable, Equatable {
    case featureDisabled
    case notConfigured
    case authenticationRequired
    case network
    case temporaryBackendFailure
    case decoding
    case invalidResponse
    case unauthorized
    case forbidden
    case rateLimited
    case server(code: String, message: String)

    var errorDescription: String? {
        switch self {
        case .featureDisabled:
            return "Paid Plans are currently unavailable."
        case .notConfigured:
            return "Paid Plans are not configured yet."
        case .authenticationRequired:
            return "Sign in to your Listenify account first."
        case .network:
            return "Could not reach Listenify. Check your connection and try again."
        case .temporaryBackendFailure:
            return "Paid Plans are temporarily unavailable. Try again in a moment."
        case .decoding, .invalidResponse:
            return "Listenify returned an unexpected response. Try again."
        case .unauthorized:
            return "Your Listenify session could not be verified. Sign in again."
        case .forbidden:
            return "This account cannot perform that action."
        case .rateLimited:
            return "Too many attempts. Wait a few minutes and try again."
        case .server(_, let message):
            return message
        }
    }
}

enum PKActivationError: LocalizedError, Sendable, Equatable {
    case authenticationRequired
    case invalidKey
    case expiredKey
    case alreadyRedeemed
    case revokedKey
    case disabledKey
    case accountRestricted
    case redemptionLimitReached
    case conflictingMembership
    case planUnavailable
    case networkFailure
    case temporaryBackendFailure
    case paidPlansUnavailable
    case rateLimited
    case malformedKey

    var errorDescription: String? {
        switch self {
        case .authenticationRequired:
            return "Sign in to your Listenify account before activating a plan."
        case .invalidKey:
            return "This activation key is not valid. Check the key and try again."
        case .expiredKey:
            return "This activation key has expired."
        case .alreadyRedeemed:
            return "This activation key has already been redeemed."
        case .revokedKey:
            return "This activation key has been revoked."
        case .disabledKey:
            return "This activation key is disabled."
        case .accountRestricted:
            return "This activation key cannot be used with this account."
        case .redemptionLimitReached:
            return "This activation key has reached its redemption limit."
        case .conflictingMembership:
            return "Your account already has a membership that conflicts with this key."
        case .planUnavailable:
            return "The plan for this activation key is not available right now."
        case .networkFailure:
            return "Could not connect. Check your connection and try again."
        case .temporaryBackendFailure:
            return "Activation is temporarily unavailable. Try again in a moment."
        case .paidPlansUnavailable:
            return "Paid Plans are currently unavailable."
        case .rateLimited:
            return "Too many attempts. Wait a few minutes and try again."
        case .malformedKey:
            return "Enter a complete activation key."
        }
    }

    var title: String {
        switch self {
        case .authenticationRequired: return "Account Required"
        case .invalidKey, .malformedKey: return "Invalid Activation Key"
        case .expiredKey: return "Key Expired"
        case .alreadyRedeemed: return "Already Redeemed"
        case .revokedKey, .disabledKey: return "Key Unavailable"
        case .accountRestricted: return "Account Restriction"
        case .redemptionLimitReached: return "Redemption Limit Reached"
        case .conflictingMembership: return "Membership Conflict"
        case .networkFailure: return "Connection Problem"
        case .temporaryBackendFailure, .paidPlansUnavailable, .rateLimited: return "Try Again Later"
        case .planUnavailable: return "Plan Unavailable"
        }
    }
}
