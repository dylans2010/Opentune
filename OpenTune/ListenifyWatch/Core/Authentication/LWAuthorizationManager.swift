import Combine
import Foundation

/// The scoped authorization the iPhone issues to this watch. It is not a
/// password, not a raw user id and not a long-lived account token.
struct LCWAuthorizationGrant: Codable, Sendable, Equatable {
    var watchInstallationID: String
    var accountScope: String
    var grantID: String
    var issuedAt: Date
    var expiresAt: Date
    var scopes: [String]

    init(
        watchInstallationID: String,
        accountScope: String,
        grantID: String = UUID().uuidString,
        issuedAt: Date = Date(),
        expiresAt: Date = Date().addingTimeInterval(60 * 60 * 24 * 30),
        scopes: [String] = ["playback", "library", "sync"]
    ) {
        self.watchInstallationID = watchInstallationID
        self.accountScope = accountScope
        self.grantID = grantID
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.scopes = scopes
    }

    func isExpired(at date: Date = Date()) -> Bool { date >= expiresAt }

    func grants(_ scope: String) -> Bool { scopes.contains(scope) }
}

/// Owns the watch's authorization state. Companion-assisted only: the iPhone
/// authorizes, the watch stores the scoped grant in the Keychain, and a sign-out
/// on either side revokes it.
@MainActor
final class LWAuthorizationManager: ObservableObject {
    static let shared = LWAuthorizationManager()

    @Published private(set) var isAuthorized: Bool = false
    @Published private(set) var authorizationExpiresAt: Date?
    @Published private(set) var accountScope: String?
    @Published private(set) var lastError: String?

    private var grant: LCWAuthorizationGrant?
    private let defaults = UserDefaults.standard

    private init() {
        validateOnLaunch()
    }

    // MARK: Grant handling

    func accept(_ grant: LCWAuthorizationGrant) {
        guard grant.watchInstallationID == LWInstallationIdentity.currentID() || grant.watchInstallationID.isEmpty else {
            lastError = "This authorization belongs to a different Apple Watch."
            isAuthorized = false
            return
        }
        guard !grant.isExpired() else {
            lastError = "The authorization expired. Connect the Apple Watch again."
            self.grant = nil
            isAuthorized = false
            LWKeychain.remove(account: LCWIdentity.keychainAuthorizationAccount)
            return
        }
        guard let data = try? LCWCodec.encode(grant), LWKeychain.set(data, account: LCWIdentity.keychainAuthorizationAccount, access: .afterFirstUnlock) else {
            lastError = "The authorization could not be stored securely."
            isAuthorized = false
            return
        }
        self.grant = grant
        isAuthorized = true
        authorizationExpiresAt = grant.expiresAt
        accountScope = grant.accountScope
        lastError = nil
        defaults.set(grant.accountScope, forKey: LCWIdentity.accountScopeDefaultsKey)
        LWPairingManager.shared.markSyncPending()
    }

    /// Called on launch and when the app returns to the foreground.
    func validateOnLaunch() {
        guard let data = LWKeychain.data(account: LCWIdentity.keychainAuthorizationAccount),
              let stored = try? LCWCodec.decode(LCWAuthorizationGrant.self, from: data) else {
            grant = nil
            isAuthorized = false
            authorizationExpiresAt = nil
            accountScope = defaults.string(forKey: LCWIdentity.accountScopeDefaultsKey)
            return
        }
        if stored.isExpired() {
            grant = nil
            isAuthorized = false
            authorizationExpiresAt = stored.expiresAt
            accountScope = stored.accountScope
            lastError = "The authorization expired. Open Listenify on your iPhone to renew it."
            return
        }
        grant = stored
        isAuthorized = true
        authorizationExpiresAt = stored.expiresAt
        accountScope = stored.accountScope
        lastError = nil
    }

    /// Propagates a sign-out from the iPhone or the watch.
    func signOut() {
        LWKeychain.remove(account: LCWIdentity.keychainAuthorizationAccount)
        grant = nil
        isAuthorized = false
        authorizationExpiresAt = nil
        accountScope = nil
        defaults.removeObject(forKey: LCWIdentity.accountScopeDefaultsKey)
        lastError = nil
    }

    func hasScope(_ scope: String) -> Bool {
        guard isAuthorized, let grant else { return false }
        return grant.grants(scope)
    }

    var authorizationDaysRemaining: Int? {
        guard let authorizationExpiresAt else { return nil }
        let interval = authorizationExpiresAt.timeIntervalSinceNow
        guard interval > 0 else { return 0 }
        return Int(interval / 86_400)
    }
}
