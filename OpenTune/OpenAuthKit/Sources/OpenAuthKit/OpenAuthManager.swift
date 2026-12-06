import Auth0
import Combine
import Foundation

/// Pure JWT payload decoder for extracting standard OpenID Connect user claims from an Auth0 ID token.
public enum OpenAuthJWTDecoder: Sendable {
    private struct Payload: Decodable {
        let sub: String?
        let email: String?
        let name: String?
        let nickname: String?
        let picture: String?
        let emailVerified: Bool?

        enum CodingKeys: String, CodingKey {
            case sub
            case email
            case name
            case nickname
            case picture
            case emailVerified = "email_verified"
        }
    }

    /// Decodes an `OpenAuthUser` from the payload segment of a JWT ID token.
    /// Returns `nil` if the token is malformed or missing a non-empty `sub` claim.
    public static func decodeUser(from idToken: String) -> OpenAuthUser? {
        guard let payloadData = decodePayloadData(from: idToken),
              let payload = try? JSONDecoder().decode(Payload.self, from: payloadData),
              let sub = payload.sub?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sub.isEmpty else {
            return nil
        }

        let pictureURL: URL? = payload.picture.flatMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : URL(string: trimmed)
        }

        return OpenAuthUser(
            id: sub,
            email: payload.email,
            name: payload.name,
            nickname: payload.nickname,
            pictureURL: pictureURL,
            emailVerified: payload.emailVerified ?? false
        )
    }

    /// Base64URL-decodes the payload (second segment) of a standard three-part JWT.
    public static func decodePayloadData(from jwt: String) -> Data? {
        let segments = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 else { return nil }

        var base64 = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        let remainder = base64.count % 4
        if remainder == 1 {
            return nil
        }
        if remainder > 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }

        return Data(base64Encoded: base64)
    }
}

/// Central authentication manager for OpenTunes accounts backed by Auth0 Universal Login
/// and `CredentialsManager`.
@MainActor
public final class OpenAuthManager: ObservableObject {
    @Published public private(set) var state: OpenAuthState = .signedOut
    @Published public private(set) var currentUser: OpenAuthUser?
    @Published public var lastErrorMessage: String?

    /// Whether a user is currently signed in.
    public var isAuthenticated: Bool {
        currentUser != nil
    }

    /// Whether `Auth0.plist` is present and valid in the configured bundle.
    public var isConfigured: Bool {
        OpenAuthConfiguration.isConfigured(in: bundle)
    }

    /// Privacy-safe view of the Auth0 configuration and the callback scheme (safe for settings screens).
    public var configurationDiagnostics: OpenAuthDiagnostics {
        OpenAuthConfiguration.diagnostics(in: bundle)
    }

    /// Optional hook invoked after Auth0 authentication/restoration so Firebase Auth or other
    /// downstream services can exchange the Auth0 ID token without a circular package dependency.
    public var onFirebaseTokenExchange: (@Sendable (_ idToken: String) async throws -> Void)?

    /// Optional hook invoked during sign-out to clear downstream service sessions (e.g. Firebase).
    public var onSignOutCleanup: (@Sendable () async -> Void)?

    private let bundle: Bundle
    private var _credentialsManager: CredentialsManager?

    private static let defaultScope = "openid profile email offline_access"

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

    /// Lazily instantiates Auth0's `CredentialsManager` only after verifying `Auth0.plist` is configured.
    private func resolvedCredentialsManager() -> CredentialsManager? {
        guard isConfigured else { return nil }
        if let existing = _credentialsManager {
            return existing
        }
        let auth = bundle == .main ? Auth0.authentication() : Auth0.authentication(bundle: bundle)
        let manager = CredentialsManager(authentication: auth)
        _credentialsManager = manager
        return manager
    }

    /// Silently restores an existing Auth0 session from Keychain if renewable credentials exist.
    public func restoreSession() async {
        guard let credentialsManager = resolvedCredentialsManager() else {
            currentUser = nil
            state = .signedOut
            return
        }

        guard credentialsManager.hasValid() || credentialsManager.canRenew() else {
            currentUser = nil
            state = .signedOut
            return
        }

        do {
            let credentials = try await credentialsManager.credentials()
            guard let user = await resolveUser(from: credentials) else {
                currentUser = nil
                state = .signedOut
                return
            }

            if let exchange = onFirebaseTokenExchange {
                try await exchange(credentials.idToken)
            }

            currentUser = user
            state = .signedIn(user)
            lastErrorMessage = nil
        } catch {
            currentUser = nil
            state = .signedOut
        }
    }

    /// Presents Auth0 Universal Login for signing into an existing OpenTunes account.
    public func signIn() async {
        await authenticate(screenHint: nil)
    }

    /// Presents Auth0 Universal Login directly on the sign-up screen for creating a new OpenTunes account.
    public func createAccount() async {
        await authenticate(screenHint: "signup")
    }

    /// Clears the Auth0 browser session, removes stored Keychain credentials, and runs `onSignOutCleanup`.
    public func signOut() async {
        if isConfigured {
            do {
                if bundle == .main {
                    try await Auth0.webAuth().clearSession()
                } else {
                    try await Auth0.webAuth(bundle: bundle).clearSession()
                }
            } catch {
                // Continue clearing local credentials even if the browser logout sheet was dismissed.
            }
            _ = resolvedCredentialsManager()?.clear()
        }

        if let cleanup = onSignOutCleanup {
            await cleanup()
        }

        currentUser = nil
        state = .signedOut
        lastErrorMessage = nil
    }

    /// Returns a fresh Auth0 ID token, renewing stored credentials via `CredentialsManager` if needed.
    public func freshIDToken() async throws -> String {
        guard let credentialsManager = resolvedCredentialsManager() else {
            throw OpenAuthError.missingConfiguration
        }

        guard isAuthenticated || credentialsManager.hasValid() || credentialsManager.canRenew() else {
            throw OpenAuthError.notSignedIn
        }

        do {
            let credentials = try await credentialsManager.credentials()
            let token = credentials.idToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else {
                throw OpenAuthError.notSignedIn
            }
            return token
        } catch let error as OpenAuthError {
            throw error
        } catch {
            throw OpenAuthError.authenticationFailed(error.localizedDescription)
        }
    }

    private func authenticate(screenHint: String?) async {
        guard let credentialsManager = resolvedCredentialsManager() else {
            lastErrorMessage = OpenAuthError.missingConfiguration.localizedDescription
            currentUser = nil
            state = .signedOut
            return
        }

        // Auth0.swift returns to the bundle identifier, so an unregistered scheme means Universal
        // Login can never come back to us. Fail with an actionable message instead of a silent cancel.
        let diagnostics = OpenAuthConfiguration.diagnostics(in: bundle)
        guard diagnostics.isRedirectSchemeRegistered else {
            state = .signedOut
            lastErrorMessage = "Sign-in can't finish yet: the URL scheme “\(diagnostics.redirectScheme)” is not registered in this app's Info.plist. Add it to CFBundleURLTypes, then try again. Auth0 must also allow \(diagnostics.callbackURLTemplate) as a callback URL."
            return
        }

        state = .signingIn
        lastErrorMessage = nil

        do {
            let credentials = try await Self.startWebAuth(
                bundle: bundle,
                scope: Self.defaultScope,
                screenHint: screenHint
            )
            _ = credentialsManager.store(credentials: credentials)

            guard let user = await resolveUser(from: credentials) else {
                throw OpenAuthError.authenticationFailed("Unable to read your OpenTunes profile from Auth0.")
            }

            if let exchange = onFirebaseTokenExchange {
                do {
                    try await exchange(credentials.idToken)
                } catch {
                    throw OpenAuthError.tokenExchangeFailed(error.localizedDescription)
                }
            }

            currentUser = user
            state = .signedIn(user)
            lastErrorMessage = nil
        } catch let webAuthError as WebAuthError where webAuthError == .userCancelled {
            currentUser = nil
            state = .signedOut
            lastErrorMessage = nil
        } catch let authError as OpenAuthError {
            currentUser = nil
            state = .signedOut
            if authError != .cancelled {
                lastErrorMessage = authError.localizedDescription
            }
        } catch {
            currentUser = nil
            state = .signedOut
            lastErrorMessage = OpenAuthError.authenticationFailed(error.localizedDescription).localizedDescription
        }
    }

    private static func startWebAuth(
        bundle: Bundle,
        scope: String,
        screenHint: String?
    ) async throws -> Credentials {
        try await withCheckedThrowingContinuation { continuation in
            var webAuth = (bundle == .main ? Auth0.webAuth() : Auth0.webAuth(bundle: bundle))
                .scope(scope)
            if let screenHint {
                webAuth = webAuth.parameters(["screen_hint": screenHint])
            }
            webAuth.start { result in
                continuation.resume(with: result)
            }
        }
    }

    private func resolveUser(from credentials: Credentials) async -> OpenAuthUser? {
        if let decoded = OpenAuthJWTDecoder.decodeUser(from: credentials.idToken) {
            return decoded
        }

        guard !credentials.accessToken.isEmpty else {
            return nil
        }

        do {
            let auth = bundle == .main ? Auth0.authentication() : Auth0.authentication(bundle: bundle)
            let info = try await auth
                .userInfo(withAccessToken: credentials.accessToken)
                .start()

            return OpenAuthUser(
                id: info.sub,
                email: info.email,
                name: info.name,
                nickname: info.nickname,
                pictureURL: info.picture,
                emailVerified: info.emailVerified ?? false
            )
        } catch {
            return nil
        }
    }
}
