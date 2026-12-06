import Foundation

/// Inspects an app bundle for a valid `Auth0.plist` without exposing raw credentials.
public enum OpenAuthConfiguration: Sendable {
    private static let plistName = "Auth0"
    private static let domainKey = "Domain"
    private static let clientIdKey = "ClientId"

    /// Returns `true` if `Auth0.plist` exists in `bundle` and contains valid, non-placeholder
    /// `Domain` and `ClientId` values.
    public static func isConfigured(in bundle: Bundle = .main) -> Bool {
        guard let dictionary = loadPlistDictionary(in: bundle) else {
            return false
        }
        return isConfigured(plistDictionary: dictionary)
    }

    /// Validates an already-loaded `Auth0.plist` dictionary.
    public static func isConfigured(plistDictionary: [String: Any]) -> Bool {
        guard let rawDomain = plistDictionary[domainKey] as? String,
              let rawClientId = plistDictionary[clientIdKey] as? String else {
            return false
        }
        return isValidDomain(rawDomain) && isValidClientId(rawClientId)
    }

    /// Returns a privacy-safe masked representation of the configured Auth0 domain,
    /// or `nil` if `Auth0.plist` is missing or invalid. Never exposes `ClientId`.
    public static func maskedDomain(in bundle: Bundle = .main) -> String? {
        guard let dictionary = loadPlistDictionary(in: bundle),
              isConfigured(plistDictionary: dictionary),
              let domain = dictionary[domainKey] as? String else {
            return nil
        }
        return maskedDomain(from: domain)
    }

    /// Formats a domain string by masking the tenant prefix while keeping the host suffix recognizable.
    public static func maskedDomain(from domain: String) -> String? {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidDomain(trimmed) else { return nil }

        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard let first = parts.first, parts.count >= 2 else {
            return "***"
        }

        let maskedPrefix: String
        if first.count <= 2 {
            maskedPrefix = String(repeating: "*", count: max(first.count, 2))
        } else {
            let visiblePrefix = first.prefix(2)
            maskedPrefix = "\(visiblePrefix)***"
        }

        let suffix = parts.dropFirst().joined(separator: ".")
        return "\(maskedPrefix).\(suffix)"
    }

    private static func loadPlistDictionary(in bundle: Bundle) -> [String: Any]? {
        guard let url = bundle.url(forResource: plistName, withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = object as? [String: Any] else {
            return nil
        }
        return dictionary
    }

    private static func isValidDomain(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !isPlaceholder(trimmed),
              !trimmed.contains("://"),
              !trimmed.contains("/"),
              !trimmed.contains(" "),
              trimmed.contains(".") else {
            return false
        }
        return true
    }

    private static func isValidClientId(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !isPlaceholder(trimmed),
              !trimmed.contains(" ") else {
            return false
        }
        return true
    }

    private static func isPlaceholder(_ value: String) -> Bool {
        let upper = value.uppercased()
        if upper.contains("YOUR_") || upper.contains("PLACEHOLDER") || upper.contains("REPLACE_ME") {
            return true
        }
        if value.hasPrefix("<") && value.hasSuffix(">") {
            return true
        }
        if value.hasPrefix("$(") && value.hasSuffix(")") {
            return true
        }
        let lower = value.lowercased()
        if lower == "example.auth0.com" || lower == "your-tenant.auth0.com" || lower == "changeme" {
            return true
        }
        return false
    }
}
