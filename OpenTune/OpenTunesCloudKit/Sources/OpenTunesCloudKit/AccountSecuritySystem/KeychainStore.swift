import Foundation
import Security

/// Minimal Keychain wrapper for account-scoped secrets.
///
/// Used for the installation identity and the authenticated session material
/// handed in by Auth0/Firebase. Tokens are never written to UserDefaults,
/// logs, or ordinary JSON files.
/// `SecItem*` calls are synchronous and thread-safe; the class is marked
/// `@unchecked Sendable` so value-typed stores can own one.
public final class KeychainStore: @unchecked Sendable {
    public enum KeychainError: Error, Sendable {
        case unhandled(OSStatus)
    }

    private let service: String

    /// The data-protection keychain requires an application identifier
    /// entitlement. macOS builds signed for local development do not always
    /// carry one, so macOS uses the login keychain instead.
    private static var usesDataProtectionKeychain: Bool {
        #if os(macOS)
        return false
        #else
        return true
        #endif
    }

    public init(service: String = "com.opentune.cloudkit") {
        self.service = service
    }

    public func string(for account: String) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if Self.usesDataProtectionKeychain {
            query[kSecUseDataProtectionKeychain as String] = true
        }

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    public func set(_ value: String, for account: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw KeychainError.unhandled(errSecParam)
        }

        var base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if Self.usesDataProtectionKeychain {
            base[kSecUseDataProtectionKeychain as String] = true
        }

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]

        let updateStatus = SecItemUpdate(base as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainError.unhandled(updateStatus)
        }

        var addQuery = base
        for (key, value) in attributes { addQuery[key] = value }
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unhandled(addStatus)
        }
    }

    public func remove(_ account: String) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if Self.usesDataProtectionKeychain {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        SecItemDelete(query as CFDictionary)
    }
}
