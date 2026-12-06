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

    // MARK: - Redirect (Callback) Scheme

    /// Every custom URL scheme declared by the bundle's `CFBundleURLTypes`, in declaration order.
    public static func registeredURLSchemes(in bundle: Bundle = .main) -> [String] {
        guard let types = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
            return []
        }
        var schemes: [String] = []
        for type in types {
            for scheme in (type["CFBundleURLSchemes"] as? [String]) ?? [] {
                let trimmed = scheme.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !schemes.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
                schemes.append(trimmed)
            }
        }
        return schemes
    }

    /// The scheme Auth0.swift uses to hand the Universal Login result back to the app.
    /// Auth0.swift always returns to the bundle identifier, so that is what must be registered.
    public static func redirectScheme(in bundle: Bundle = .main) -> String {
        if let identifier = bundle.bundleIdentifier, !identifier.isEmpty {
            return identifier
        }
        return registeredURLSchemes(in: bundle).first ?? "opentune"
    }

    /// `true` when the bundle registered the scheme Auth0.swift will use for the callback.
    public static func isRedirectSchemeRegistered(in bundle: Bundle = .main) -> Bool {
        let wanted = redirectScheme(in: bundle)
        return registeredURLSchemes(in: bundle).contains { $0.caseInsensitiveCompare(wanted) == .orderedSame }
    }

    /// Non-secret description of the callback URL Auth0 must be allowed to redirect to.
    public static func callbackURLTemplate(in bundle: Bundle = .main) -> String {
        let scheme = redirectScheme(in: bundle)
        let host = maskedDomain(in: bundle) ?? "<your-tenant>.auth0.com"
        #if os(macOS)
        let platform = "macos"
        #elseif os(visionOS)
        let platform = "visionos"
        #else
        let platform = "ios"
        #endif
        return "\(scheme)://\(host)/\(platform)/\(scheme)/callback"
    }

    /// Privacy-safe configuration report for debug/settings surfaces. Never includes the client id.
    public static func diagnostics(in bundle: Bundle = .main) -> OpenAuthDiagnostics {
        let configured = isConfigured(in: bundle)
        let domain = maskedDomain(in: bundle)
        let scheme = redirectScheme(in: bundle)
        let registered = isRedirectSchemeRegistered(in: bundle)

        var summary = configured ? "Auth0 configured" : "Auth0 not configured"
        if let domain {
            summary += " (\(domain))"
        }
        summary += " · callback scheme \(scheme) "
        summary += registered ? "registered" : "missing from Info.plist CFBundleURLTypes"

        return OpenAuthDiagnostics(
            isConfigured: configured,
            maskedDomain: domain,
            bundleIdentifier: scheme,
            redirectScheme: scheme,
            isRedirectSchemeRegistered: registered,
            callbackURLTemplate: callbackURLTemplate(in: bundle),
            summary: summary
        )
    }
}

/// Privacy-safe snapshot of how Auth0 is configured for this bundle.
/// Values are safe to display in a settings screen: the tenant prefix is masked and the client id is never exposed.
public struct OpenAuthDiagnostics: Sendable, Equatable {
    public let isConfigured: Bool
    public let maskedDomain: String?
    public let bundleIdentifier: String
    public let redirectScheme: String
    public let isRedirectSchemeRegistered: Bool
    public let callbackURLTemplate: String
    public let summary: String

    public init(
        isConfigured: Bool,
        maskedDomain: String?,
        bundleIdentifier: String,
        redirectScheme: String,
        isRedirectSchemeRegistered: Bool,
        callbackURLTemplate: String,
        summary: String
    ) {
        self.isConfigured = isConfigured
        self.maskedDomain = maskedDomain
        self.bundleIdentifier = bundleIdentifier
        self.redirectScheme = redirectScheme
        self.isRedirectSchemeRegistered = isRedirectSchemeRegistered
        self.callbackURLTemplate = callbackURLTemplate
        self.summary = summary
    }
}
