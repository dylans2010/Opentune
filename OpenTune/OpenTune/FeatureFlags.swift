import Foundation

enum FeatureFlags {

    static let socialFeatures = "com.OpenTunes.SocialFeatures.isEnabled"
    static let authService = "com.OpenTunes.AuthService.isEnabled"
    static let identifierSuffix = "isEnabled"
    static let plistName = "FeatureFlagsList"
    static var all: [String: Bool] { registry }

    static func isEnabled(_ identifier: String) -> Bool {
        registry[identifier] ?? false
    }

    private static let registry: [String: Bool] = loadRegistry()

    private static func loadRegistry() -> [String: Bool] {
        guard let url = Bundle.main.url(forResource: plistName, withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let propertyList = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let entries = propertyList as? [String: Any] else {
            return [:]
        }

        var flags: [String: Bool] = [:]
        for (identifier, value) in entries {
            guard identifier.hasSuffix(identifierSuffix) else { continue }
            if let enabled = value as? Bool {
                flags[identifier] = enabled
            } else if let number = value as? NSNumber {
                flags[identifier] = number.boolValue
            }
        }
        return flags
    }
}
