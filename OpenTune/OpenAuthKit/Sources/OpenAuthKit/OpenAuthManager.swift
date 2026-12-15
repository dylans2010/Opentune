import Auth0
import Combine
import Foundation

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

@MainActor
public final class OpenAuthManager: ObservableObject {
    @Published public private(set) var state: OpenAuthState = .signedOut
    @Published public private(set) var currentUser: OpenAuthUser?
    @Published public var lastErrorMessage: String?

    public var isAuthenticated: Bool {
        currentUser != nil
    }

    public var isConfigured: Bool {
        OpenAuthConfiguration.isConfigured(in: bundle)
    }

    /// The social identity providers offered as dedicated sign-in buttons,
    /// read from `SocialProviders` in `Auth0.plist` (or the default set).
    public var enabledProviders: [OpenAuthProvider] {
        OpenAuthConfiguration.socialProviders(in: bundle)
    }

    public var configurationDiagnostics: OpenAuthDiagnostics {
        OpenAuthConfiguration.diagnostics(in: bundle)
    }

    public var onFirebaseTokenExchange: (@Sendable (_ idToken: String) async throws -> Void)?

    public var onSignOutCleanup: (@Sendable () async -> Void)?

    private let bundle: Bundle
    private var _credentialsManager: CredentialsManager?

    private static let defaultScope = "openid profile email offline_access"

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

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

    public func signIn() async {
        await authenticate(screenHint: nil, connection: nil)
    }

    public func createAccount() async {
        await authenticate(screenHint: "signup", connection: nil)
    }

    /// Skips the Universal Login provider chooser and sends the user
    /// straight to one social connection (e.g. Google, Apple, GitHub). The
    /// connection must be enabled in the Auth0 dashboard.
    public func signIn(with provider: OpenAuthProvider) async {
        await authenticate(screenHint: nil, connection: provider.connection)
    }

    public func createAccount(with provider: OpenAuthProvider) async {
        await authenticate(screenHint: "signup", connection: provider.connection)
    }

    public func signOut() async {
        if isConfigured {
            do {
                if bundle == .main {
                    try await Auth0.webAuth().clearSession()
                } else {
                    try await Auth0.webAuth(bundle: bundle).clearSession()
                }
            } catch {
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

    private func authenticate(screenHint: String?, connection: String?) async {
        guard let credentialsManager = resolvedCredentialsManager() else {
            lastErrorMessage = OpenAuthError.missingConfiguration.localizedDescription
            currentUser = nil
            state = .signedOut
            return
        }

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
                screenHint: screenHint,
                connection: connection
            )
            _ = credentialsManager.store(credentials: credentials)

            guard let user = await resolveUser(from: credentials) else {
                throw OpenAuthError.authenticationFailed("Unable to read your Listenify profile from Auth0.")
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
        screenHint: String?,
        connection: String?
    ) async throws -> Credentials {
        try await withCheckedThrowingContinuation { continuation in
            var webAuth = (bundle == .main ? Auth0.webAuth() : Auth0.webAuth(bundle: bundle))
                .scope(scope)
            if let screenHint {
                webAuth = webAuth.parameters(["screen_hint": screenHint])
            }
            if let connection {
                webAuth = webAuth.connection(connection)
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
