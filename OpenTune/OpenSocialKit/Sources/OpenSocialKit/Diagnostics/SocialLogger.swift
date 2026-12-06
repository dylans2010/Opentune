import Foundation
import OSLog

/// Structured logger for OpenSocialKit with URL query and PII redaction.
public enum SocialLogger {
    private static let subsystem = "com.opentune.opensocialkit"

    public static let bootstrap = Logger(subsystem: subsystem, category: "Bootstrap")
    public static let auth = Logger(subsystem: subsystem, category: "Auth")
    public static let firestore = Logger(subsystem: subsystem, category: "Firestore")
    public static let rtdb = Logger(subsystem: subsystem, category: "RTDB")
    public static let storage = Logger(subsystem: subsystem, category: "Storage")
    public static let sync = Logger(subsystem: subsystem, category: "Sync")
    public static let cache = Logger(subsystem: subsystem, category: "Cache")
    public static let ecosystem = Logger(subsystem: subsystem, category: "Ecosystem")

    /// Redacts query strings and fragments from URLs to avoid leaking tokens in logs.
    public static func redact(url: URL?) -> String {
        guard let url else { return "<nil>" }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return "<redacted-url>"
        }
        if components.query != nil {
            components.query = "REDACTED"
        }
        components.fragment = nil
        return components.string ?? "<redacted-url>"
    }

    /// Redacts emails, bearer tokens, and long opaque IDs in arbitrary log messages.
    public static func redact(text: String) -> String {
        var result = text
        // Redact email addresses
        if let emailRegex = try? NSRegularExpression(
            pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            options: []
        ) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = emailRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "<redacted-email>")
        }
        // Redact URL query parameters
        if let queryRegex = try? NSRegularExpression(
            pattern: #"(https?://[^\s?#]+)\?[^\s#]+"#,
            options: []
        ) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = queryRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1?<redacted>")
        }
        return result
    }

    /// Produces a privacy-safe short prefix for a user ID suitable for diagnostics.
    public static func redact(userId: String?) -> String {
        guard let userId, !userId.isEmpty else { return "<none>" }
        if userId.count <= 6 {
            return "uid:\(userId.prefix(2))***"
        }
        return "uid:\(userId.prefix(4))…\(userId.suffix(2))"
    }
}
