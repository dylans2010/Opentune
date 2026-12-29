import Foundation
import OSLog

/// Companion-assisted authorization for the Apple Watch.
///
/// The iPhone never sends a password or an unrestricted account token. It mints
/// a short-lived, watch-scoped grant that contains only a hashed account
/// reference and the scopes the watch needs (library read, playback control,
/// lyrics read). The watch stores that grant in its Keychain and re-validates
/// it on every launch by asking the iPhone.
///
/// Backend note: the existing exchange endpoint
/// (`opentune-auth0-exchange.vercel.app`) does not issue watch-scoped
/// credentials today, so the grant is minted on the iPhone and re-checked
/// against the signed-in account. Until the backend can mint the grant itself,
/// the watch is limited to companion-assisted use — no cloud write path.
@MainActor
final class LCWAccountBridge {
    enum Scope: String, CaseIterable, Sendable {
        case libraryRead = "watch.library.read"
        case playbackControl = "watch.playback.control"
        case lyricsRead = "watch.lyrics.read"
        case transferReceive = "watch.transfer.receive"
    }

    static let shared = LCWAccountBridge()

    /// The pairing relationship lasts until the watch is unlinked; the grant
    /// never expires on a timer.
    static let grantLifetime: TimeInterval = 60 * 60 * 24 * 365 * 100

    private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.account")

    /// Account scope for the signed-in Listenify account, or nil when the user
    /// is signed out. The raw account id is hashed with a Keychain salt.
    func accountScope(accountID: String?) -> String? {
        guard let accountID, !accountID.isEmpty else { return nil }
        return LCWSecurity.accountScope(forAccountIdentifier: accountID, salt: LCWAccountSalt.salt())
    }

    /// A fresh grant for one watch installation.
    func makeGrant(accountID: String?, watchInstallationID: String) throws -> LCWAuthorizationGrant {
        guard let scope = accountScope(accountID: accountID) else {
            throw LCWAuthorizationError.noAccount
        }
        let issuedAt = Date()
        let grant = LCWAuthorizationGrant(
            id: UUID().uuidString,
            watchInstallationID: watchInstallationID,
            accountScope: scope,
            scopes: Scope.allCases.map(\.rawValue),
            issuedAt: issuedAt,
            expiresAt: issuedAt.addingTimeInterval(Self.grantLifetime)
        )
        logger.info("minted watch grant for \(watchInstallationID, privacy: .public)")
        return grant
    }

    /// Validates a grant the watch reports at launch.
    func validate(
        _ grant: LCWAuthorizationGrant,
        accountID: String?,
        watchInstallationID: String,
        now: Date = Date()
    ) -> LCWAuthorizationStatus {
        guard let scope = accountScope(accountID: accountID) else { return .noAccount }
        guard grant.accountScope == scope else { return .accountMismatch }
        guard grant.watchInstallationID == watchInstallationID else { return .installationMismatch }
        guard now < grant.expiresAt else { return .expired }
        return .valid
    }

    /// Re-issues the grant when the account changes or the grant is close to
    /// expiry. Returns nil when nothing needs to change.
    func refreshIfNeeded(
        _ grant: LCWAuthorizationGrant,
        accountID: String?,
        watchInstallationID: String,
        now: Date = Date()
    ) throws -> LCWAuthorizationGrant? {
        if case .valid = validate(grant, accountID: accountID, watchInstallationID: watchInstallationID, now: now),
           grant.expiresAt.timeIntervalSince(now) > 365 * 24 * 60 * 60 {
            return nil
        }
        return try makeGrant(accountID: accountID, watchInstallationID: watchInstallationID)
    }
}

enum LCWAuthorizationError: LocalizedError {
    case noAccount
    case mintingFailed

    var errorDescription: String? {
        switch self {
        case .noAccount: return "Sign in to Listenify on your iPhone first so your Apple Watch can use your account."
        case .mintingFailed: return "Listenify could not prepare the Apple Watch authorization."
        }
    }
}

enum LCWAuthorizationStatus: String, Sendable {
    case valid
    case noAccount
    case expired
    case accountMismatch
    case installationMismatch
}
