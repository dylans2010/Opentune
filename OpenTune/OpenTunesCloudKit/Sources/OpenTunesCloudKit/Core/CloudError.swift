import Foundation

/// Errors surfaced by OpenTunesCloudKit.
///
/// Messages are safe to show: they never contain tokens, subjects or account
/// identifiers. Backend-provided messages are only used when they come from a
/// structured `{ "error": { "code", "message" } }` envelope.
public enum CloudError: Error, Sendable, Equatable, LocalizedError {
    case notConfigured
    case unauthenticated
    case permissionDenied
    case sessionRevoked
    case notFound(String)
    case conflict(String)
    case invalidPayload(String)
    case rateLimited(retryAfterSeconds: Double?)
    case server(status: Int, code: String?)
    case network
    case decoding(String)
    case persistence(String)
    case operationExpired
    case replayRejected

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "OpenTunes Cloud is not configured for this build."
        case .unauthenticated:
            return "Sign in to your OpenTunes account to continue."
        case .permissionDenied:
            return "This device is not authorized for that action."
        case .sessionRevoked:
            return "This device session was signed out on another device. Sign in again to continue."
        case .notFound(let detail):
            return detail.isEmpty ? "That item no longer exists in the cloud." : detail
        case .conflict(let detail):
            return detail.isEmpty ? "The cloud copy changed on another device." : detail
        case .invalidPayload(let detail):
            return detail.isEmpty ? "The request was rejected as invalid." : detail
        case .rateLimited:
            return "Too many requests. OpenTunes will retry automatically."
        case .server(let status, _):
            return "OpenTunes Cloud is temporarily unavailable (HTTP \(status))."
        case .network:
            return "The network connection was lost. Your changes are saved and will sync when you reconnect."
        case .decoding(let detail):
            return "The cloud response could not be read. \(detail)"
        case .persistence(let detail):
            return "Local cloud data could not be saved. \(detail)"
        case .operationExpired:
            return "That command expired before the other device could run it."
        case .replayRejected:
            return "That command was already processed."
        }
    }

    public var isRetryable: Bool {
        switch self {
        case .network, .rateLimited, .server:
            return true
        default:
            return false
        }
    }
}
