import Foundation
import Security

/// Validates and normalizes OpenTune social usernames and generates opaque tokens.
public enum UsernameValidator {
    public static let minLength = 3
    public static let maxLength = 24

    /// Reserved handles that cannot be claimed by end users.
    public static let reservedUsernames: Set<String> = [
        "admin", "administrator", "support", "help", "opentune", "opensocial",
        "system", "root", "moderator", "mod", "staff", "official", "security",
        "api", "auth", "login", "signup", "settings", "profile", "discover",
        "search", "library", "home", "dj", "blend", "room", "rooms", "session",
        "sessions", "playlist", "playlists", "null", "undefined", "guest", "anonymous",
    ]

    /// Normalizes raw user input by trimming whitespace, stripping leading `@`, and lowercasing.
    public static func normalize(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@") {
            trimmed.removeFirst()
        }
        return trimmed.lowercased()
    }

    /// Validates and returns the canonical normalized username, or throws `SocialError.invalidUsername`.
    @discardableResult
    public static func validate(_ raw: String) throws -> String {
        let normalized = normalize(raw)

        guard normalized.count >= minLength else {
            throw SocialError.invalidUsername(reason: "Must be at least \(minLength) characters.")
        }
        guard normalized.count <= maxLength else {
            throw SocialError.invalidUsername(reason: "Must be at most \(maxLength) characters.")
        }

        let allowedScalars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789._")
        guard normalized.unicodeScalars.allSatisfy({ allowedScalars.contains($0) }) else {
            throw SocialError.invalidUsername(reason: "Only lowercase letters, numbers, periods, and underscores are allowed.")
        }

        if normalized.hasPrefix(".") || normalized.hasSuffix(".") {
            throw SocialError.invalidUsername(reason: "Cannot start or end with a period.")
        }
        if normalized.contains("..") {
            throw SocialError.invalidUsername(reason: "Cannot contain consecutive periods.")
        }
        if reservedUsernames.contains(normalized) {
            throw SocialError.invalidUsername(reason: "This username is reserved.")
        }

        return normalized
    }

    /// Generates a cryptographically secure URL-safe opaque token (e.g., for invitations or join codes).
    public static func generateOpaqueToken(byteCount: Int = 24) -> String {
        let count = max(8, byteCount)
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status != errSecSuccess {
            for idx in 0..<count {
                bytes[idx] = UInt8.random(in: 0...255)
            }
        }
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Generates a short human-friendly uppercase alphanumeric join code (excluding ambiguous glyphs).
    public static func generateJoinCode(length: Int = 6) -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let targetLength = max(4, length)
        var bytes = [UInt8](repeating: 0, count: targetLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, targetLength, &bytes)
        var output = ""
        output.reserveCapacity(targetLength)
        for idx in 0..<targetLength {
            let value = status == errSecSuccess ? Int(bytes[idx]) : Int.random(in: 0..<256)
            output.append(alphabet[value % alphabet.count])
        }
        return output
    }
}
