import Foundation

/// Comprehensive typed error domain for OpenSocialKit operations.
public enum SocialError: Error, LocalizedError, Sendable, Equatable {
    case unconfigured(reason: String)
    case unauthenticated
    case anonymousNotPermitted
    case permissionDenied(String?)
    case blocked(userId: String?)
    case rateLimited(retryAfterSeconds: TimeInterval?)
    case invalidUsername(reason: String)
    case usernameTaken(String)
    case sessionNotFound(String?)
    case sessionExpired(String?)
    case trackUnavailable(trackId: String?)
    case networkUnavailable
    case conflict(String?)
    case invalidPayload(String?)
    case notFound(String?)
    case alreadyExists(String?)
    case quotaExceeded(String?)
    case cancelled
    case backendError(code: String?, message: String)
    case storageError(String)
    case encodingError(String)
    case decodingError(String)
    case unsupportedPlatformFeature(String)

    public var errorDescription: String? {
        switch self {
        case .unconfigured(let reason):
            return "Social services are not configured: \(reason)"
        case .unauthenticated:
            return "You must be signed in to perform this action."
        case .anonymousNotPermitted:
            return "This action requires a full account and is not available to guest sessions."
        case .permissionDenied(let detail):
            return detail ?? "You do not have permission to perform this action."
        case .blocked:
            return "This action cannot be completed due to user block settings."
        case .rateLimited(let retryAfter):
            if let retryAfter {
                return "Too many requests. Please try again in \(Int(ceil(retryAfter))) seconds."
            }
            return "Too many requests. Please try again shortly."
        case .invalidUsername(let reason):
            return "Invalid username: \(reason)"
        case .usernameTaken(let username):
            return "The username \"\(username)\" is already taken."
        case .sessionNotFound:
            return "The requested session could not be found."
        case .sessionExpired:
            return "This session has expired."
        case .trackUnavailable:
            return "This track is currently unavailable."
        case .networkUnavailable:
            return "No internet connection is available."
        case .conflict(let detail):
            return detail ?? "A conflicting update occurred. Please refresh and try again."
        case .invalidPayload(let detail):
            return detail ?? "The received data was invalid or malformed."
        case .notFound(let detail):
            return detail ?? "The requested item was not found."
        case .alreadyExists(let detail):
            return detail ?? "This item already exists."
        case .quotaExceeded(let detail):
            return detail ?? "The limit for this action has been reached."
        case .cancelled:
            return "The operation was cancelled."
        case .backendError(_, let message):
            return message
        case .storageError(let detail):
            return "Local storage error: \(detail)"
        case .encodingError(let detail):
            return "Failed to encode data: \(detail)"
        case .decodingError(let detail):
            return "Failed to decode data: \(detail)"
        case .unsupportedPlatformFeature(let feature):
            return "\(feature) is not supported on this platform."
        }
    }

    /// Indicates whether an operation failing with this error is generally safe to retry.
    public var isRetryable: Bool {
        switch self {
        case .networkUnavailable, .rateLimited, .conflict:
            return true
        case .backendError(let code, _):
            guard let code = code?.lowercased() else { return false }
            return code == "unavailable" || code == "deadline-exceeded" || code == "aborted" || code == "resource-exhausted"
        default:
            return false
        }
    }
}
