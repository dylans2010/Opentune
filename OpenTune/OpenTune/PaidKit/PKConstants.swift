import Foundation

/// PaidKit — paid plans, activation keys and entitlements.
/// All types, files and UI in this directory use the `PK` prefix.
enum PKConstants {
    static let systemName = "PaidKit"
    static let featureFlagIdentifier = "com.Listenify.PaidPlans.isEnabled"
    static let freePlanID = "free"
    static let keychainService = "com.listenify.paidkit"
    static let snapshotVersion = 1
    static let defaultOfflineValidityHours = 168
    static let refreshDebounceSeconds: TimeInterval = 15
    static let foregroundRefreshInterval: TimeInterval = 300
    static let accountCacheDuration: TimeInterval = 86_400

    enum Functions {
        static let getPlans = "pk-get-plans"
        static let getEntitlements = "pk-get-entitlements"
        static let redeemKey = "pk-redeem-key"
        static let patreonLink = "pk-patreon-link"
    }

    /// Trusted Ed25519 public key (raw 32-byte base64) used to verify
    /// server-signed offline entitlement snapshots.
    static let snapshotPublicKeyRawBase64 = "TAPEpaLdunzfZBbtGeOHMp/MXqwXR/1lbhExQ7JAw+I="
}
