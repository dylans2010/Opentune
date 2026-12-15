import Foundation

public enum OpenAuthConfiguration: Sendable {
    private static let plistName = "Auth0"
    private static let domainKey = "Domain"
    private static let clientIdKey = "ClientId"
    private static let socialProvidersKey = "SocialProviders"

    /// Providers shown when `Auth0.plist` does not define `SocialProviders`.
    /// Apple is listed first: App Store guideline 4.8 requires offering
    /// Sign in with Apple whenever other third-party social sign-ins exist.
    public static let defaultSocialProviders: [OpenAuthProvider] = [.apple, .google, .github]

    /// The social providers rendered as dedicated sign-in buttons. Add a
    /// `SocialProviders` string array to `Auth0.plist` (provider identifiers
    /// like `apple`, `google`, `github`, `facebook`, `microsoft`, `twitter`,
    /// `linkedin`) to override; an empty array hides the buttons.
    public static func socialProviders(in bundle: Bundle = .main) -> [OpenAuthProvider] {
        guard let dictionary = loadPlistDictionary(in: bundle) else {
            return defaultSocialProviders
        }
        return socialProviders(plistDictionary: dictionary)
    }

    public static func socialProviders(plistDictionary dictionary: [String: Any]) -> [OpenAuthProvider] {
        guard let raw = dictionary[socialProvidersKey] as? [Any] else {
            return defaultSocialProviders
        }
        return raw.compactMap { entry -> OpenAuthProvider? in
            guard let name = (entry as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
                !name.isEmpty else { return nil }
            if let provider = OpenAuthProvider(rawValue: name) {
                return provider
            }
            return OpenAuthProvider.allCases.first { $0.connection == name }
        }
    }

    public static func isConfigured(in bundle: Bundle = .main) -> Bool {
        guard let dictionary = loadPlistDictionary(in: bundle) else {
            return false
        }
        return isConfigured(plistDictionary: dictionary)
    }

    public static func isConfigured(plistDictionary: [String: Any]) -> Bool {
        guard let rawDomain = plistDictionary[domainKey] as? String,
              let rawClientId = plistDictionary[clientIdKey] as? String else {
            return false
        }
        return isValidDomain(rawDomain) && isValidClientId(rawClientId)
    }

    public static func maskedDomain(in bundle: Bundle = .main) -> String? {
        guard let dictionary = loadPlistDictionary(in: bundle),
              isConfigured(plistDictionary: dictionary),
              let domain = dictionary[domainKey] as? String else {
            return nil
        }
        return maskedDomain(from: domain)
    }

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

    public static func redirectScheme(in bundle: Bundle = .main) -> String {
        if let identifier = bundle.bundleIdentifier, !identifier.isEmpty {
            return identifier
        }
        return registeredURLSchemes(in: bundle).first ?? "opentune"
    }

    public static func isRedirectSchemeRegistered(in bundle: Bundle = .main) -> Bool {
        let wanted = redirectScheme(in: bundle)
        return registeredURLSchemes(in: bundle).contains { $0.caseInsensitiveCompare(wanted) == .orderedSame }
    }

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
