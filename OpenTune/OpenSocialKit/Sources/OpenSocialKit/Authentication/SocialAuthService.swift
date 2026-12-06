import Foundation
@preconcurrency import FirebaseAuth
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

/// Authenticated user snapshot exposed by `SocialAuthService`.
public struct SocialAuthUser: Sendable, Hashable, Identifiable {
    public var id: String { uid }
    public var uid: String
    public var email: String?
    public var displayName: String?
    public var photoURL: URL?
    public var isAnonymous: Bool
    public var isEmailVerified: Bool
    public var providerIds: [String]

    public init(
        uid: String,
        email: String? = nil,
        displayName: String? = nil,
        photoURL: URL? = nil,
        isAnonymous: Bool = false,
        isEmailVerified: Bool = false,
        providerIds: [String] = []
    ) {
        self.uid = uid
        self.email = email
        self.displayName = displayName
        self.photoURL = photoURL
        self.isAnonymous = isAnonymous
        self.isEmailVerified = isEmailVerified
        self.providerIds = providerIds
    }

    init(firebaseUser user: User) {
        self.uid = user.uid
        self.email = user.email
        self.displayName = user.displayName
        self.photoURL = user.photoURL
        self.isAnonymous = user.isAnonymous
        self.isEmailVerified = user.isEmailVerified
        self.providerIds = user.providerData.map(\.providerID)
    }
}

/// High-level authentication state of the social subsystem.
public enum SocialAuthState: Sendable, Equatable {
    case unconfigured
    case signedOut
    case signedIn(SocialAuthUser)

    public var currentUser: SocialAuthUser? {
        if case .signedIn(let user) = self {
            return user
        }
        return nil
    }

    public var isSignedIn: Bool {
        currentUser != nil
    }
}

/// Observable authentication service wrapping `FirebaseAuth` with graceful unconfigured fallback.
@MainActor
public final class SocialAuthService: ObservableObject {
    @Published public private(set) var authState: SocialAuthState = .unconfigured
    @Published public private(set) var isBusy: Bool = false

    private let bootstrap: FirebaseBootstrap
    private let keychain: SocialKeychainStore
    private var authStateHandle: AuthStateDidChangeListenerHandle?
    private var continuations: [UUID: AsyncStream<SocialAuthState>.Continuation] = [:]

    private static let lastUserIdKey = "social.lastAuthenticatedUserId"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        keychain: SocialKeychainStore = SocialKeychainStore()
    ) {
        self.bootstrap = bootstrap
        self.keychain = keychain
    }

    isolated deinit {
        if let handle = authStateHandle, let auth = try? bootstrap.auth() {
            auth.removeStateDidChangeListener(handle)
        }
    }

    public var currentUser: SocialAuthUser? {
        authState.currentUser
    }

    public var lastKnownUserId: String? {
        keychain.string(forKey: Self.lastUserIdKey)
    }

    /// Starts observing `FirebaseAuth` state changes. Safe to call when Firebase is unconfigured.
    public func startListening() {
        guard bootstrap.state.isReady, let auth = try? bootstrap.auth() else {
            updateAuthState(.unconfigured)
            return
        }

        if let existing = authStateHandle {
            auth.removeStateDidChangeListener(existing)
            authStateHandle = nil
        }

        if let user = auth.currentUser {
            updateAuthState(.signedIn(SocialAuthUser(firebaseUser: user)))
        } else {
            updateAuthState(.signedOut)
        }

        authStateHandle = auth.addStateDidChangeListener { [weak self] _, user in
            let snapshot = user.map { SocialAuthUser(firebaseUser: $0) }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let snapshot {
                    try? self.keychain.setString(snapshot.uid, forKey: Self.lastUserIdKey)
                    self.updateAuthState(.signedIn(snapshot))
                } else {
                    self.updateAuthState(.signedOut)
                }
            }
        }
    }

    /// Stops observing auth changes.
    public func stopListening() {
        if let handle = authStateHandle, let auth = try? bootstrap.auth() {
            auth.removeStateDidChangeListener(handle)
        }
        authStateHandle = nil
    }

    /// Async stream emitting the current auth state immediately and all subsequent transitions.
    public func authStateStream() -> AsyncStream<SocialAuthState> {
        let id = UUID()
        let current = authState
        return AsyncStream { continuation in
            continuation.yield(current)
            self.continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.continuations.removeValue(forKey: id)
                }
            }
        }
    }

    // MARK: - Sign In / Sign Up

    /// Signs in using a Firebase custom token minted by the backend.
    public func signInWithCustomToken(_ customToken: String) async throws -> SocialAuthUser {
        let trimmed = customToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SocialError.invalidPayload("Custom token must not be empty.")
        }
        let auth = try bootstrap.auth()
        isBusy = true
        defer { isBusy = false }

        do {
            let result = try await auth.signIn(withCustomToken: trimmed)
            let user = SocialAuthUser(firebaseUser: result.user)
            try? keychain.setString(user.uid, forKey: Self.lastUserIdKey)
            updateAuthState(.signedIn(user))
            SocialLogger.auth.info("Signed in with custom token: \(SocialLogger.redact(userId: user.uid), privacy: .public)")
            return user
        } catch {
            throw mapAuthError(error)
        }
    }

    /// Bridges an Auth0 ID token into Firebase Auth.
    ///
    /// Auth0 owns account identity end to end. The token is verified by the
    /// `exchangeAuth0Token` Cloud Function, which mints a Firebase custom token for the
    /// Auth0 subject. Firebase only holds the resulting session so Firestore and
    /// Realtime Database security rules can identify the caller; no Firebase sign-in
    /// provider (Email/Password, anonymous, …) is involved.
    public func signInWithAuth0IDToken(_ idToken: String) async throws -> SocialAuthUser {
        let trimmed = idToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SocialError.invalidPayload("Auth0 ID token must not be empty.")
        }
        guard bootstrap.state.isReady else {
            throw SocialError.backendError(code: "firebase-unconfigured", message: "Firebase is not configured for this build.")
        }

        let customToken = try await exchangeAuth0TokenForCustomToken(trimmed)
        return try await signInWithCustomToken(customToken)
    }

    /// Returns a Firebase ID token for the signed-in user, refreshing it when
    /// needed. Used by account sync as the Firebase credential.
    public func freshIDToken(forceRefresh: Bool = false) async throws -> String {
        guard let auth = try? bootstrap.auth(), let user = auth.currentUser else {
            throw SocialError.unauthenticated
        }
        return try await withCheckedThrowingContinuation { continuation in
            user.getIDTokenForcingRefresh(forceRefresh) { token, error in
                if let token, !token.isEmpty {
                    continuation.resume(returning: token)
                } else {
                    continuation.resume(throwing: error.map { self.mapAuthError($0) } ?? SocialError.unauthenticated)
                }
            }
        }
    }

    /// Calls the Auth0 token exchange endpoint and returns the minted Firebase custom token.
    ///
    /// The endpoint is an ordinary HTTPS function (Vercel), not a Firebase callable, so the
    /// Firebase project can stay on the free Spark plan.
    private func exchangeAuth0TokenForCustomToken(_ idToken: String) async throws -> String {
        var request = URLRequest(url: Auth0ExchangeConfiguration.url())
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: ["idToken": idToken])
        } catch {
            throw SocialError.encodingError("Could not encode the Auth0 token exchange request.")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw SocialError.networkUnavailable
        }

        guard let http = response as? HTTPURLResponse else {
            throw SocialError.backendError(
                code: "auth0-exchange-invalid-response",
                message: "The Auth0 token exchange returned an invalid response."
            )
        }
        guard (200..<300).contains(http.statusCode) else {
            throw mapAuth0ExchangeHTTPError(status: http.statusCode, data: data)
        }
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let customToken = payload["customToken"] as? String,
              !customToken.isEmpty else {
            throw SocialError.invalidPayload("The Auth0 token exchange returned no Firebase custom token.")
        }
        return customToken
    }

    private func mapAuth0ExchangeHTTPError(status: Int, data: Data) -> SocialError {
        let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
            .flatMap { ($0["error"] as? [String: Any])?["code"] as? String }
        switch status {
        case 400:
            return .invalidPayload("The Auth0 token exchange rejected the request.")
        case 401, 403:
            return .permissionDenied("Auth0 rejected this sign-in. Please sign in again.")
        case 404:
            return .backendError(code: "auth0-exchange-missing", message: "The Auth0 token exchange endpoint is not deployed.")
        case 412:
            return .backendError(code: "auth0-exchange-config", message: "The Auth0 token exchange is not configured on the server.")
        case 429:
            return .rateLimited(retryAfterSeconds: nil)
        case 500...599:
            return .backendError(code: "auth0-exchange-unavailable", message: "The Auth0 token exchange is temporarily unavailable. Please try again.")
        default:
            return .backendError(
                code: code ?? "auth0-exchange-\(status)",
                message: "The Auth0 token exchange failed (HTTP \(status))."
            )
        }
    }

    /// Refreshes and returns the current Firebase ID token.
    public func refreshIDToken(forceRefresh: Bool = true) async throws -> String {
        let auth = try bootstrap.auth()
        guard let currentFirebaseUser = auth.currentUser else {
            throw SocialError.unauthenticated
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                currentFirebaseUser.getIDTokenForcingRefresh(forceRefresh) { token, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let token {
                        continuation.resume(returning: token)
                    } else {
                        continuation.resume(throwing: SocialError.unauthenticated)
                    }
                }
            }
        } catch {
            throw mapAuthError(error)
        }
    }

    /// Signs out of Firebase Auth and clears the cached user marker.
    public func signOut() throws {
        guard bootstrap.state.isReady, let auth = try? bootstrap.auth() else {
            keychain.removeValue(forKey: Self.lastUserIdKey)
            updateAuthState(.unconfigured)
            return
        }
        do {
            try auth.signOut()
            keychain.removeValue(forKey: Self.lastUserIdKey)
            updateAuthState(.signedOut)
        } catch {
            throw mapAuthError(error)
        }
    }

    /// Performs direct Spark-plan cleanup of the user's Firestore/RTDB records,
    /// deletes the Firebase Auth user, and clears local auth markers.
    public func deleteAccount() async throws {
        let auth = try bootstrap.auth()
        guard let currentFirebaseUser = auth.currentUser else {
            throw SocialError.unauthenticated
        }
        let uid = currentFirebaseUser.uid
        isBusy = true
        defer { isBusy = false }

        do {
            if let firestore = try? bootstrap.firestore() {
                let userRef = firestore.collection("users").document(uid)
                if let snap = try? await userRef.getDocument(),
                   let username = snap.data()?["username"] as? String {
                    let normalized = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !normalized.isEmpty {
                        try? await firestore.collection("usernames").document(normalized).delete()
                    }
                }
                try? await userRef.collection("private").document("settings").delete()
                try? await userRef.delete()
            }

            if let database = try? bootstrap.database() {
                _ = try? await database.reference(withPath: "presence/\(uid)").removeValue()
                _ = try? await database.reference(withPath: "listeningStatus/\(uid)").removeValue()
            }

            try await currentFirebaseUser.delete()
            keychain.removeValue(forKey: Self.lastUserIdKey)
            updateAuthState(.signedOut)
        } catch {
            throw mapAuthError(error)
        }
    }

    /// Guard helper requiring an authenticated user (optionally rejecting anonymous sessions).
    public func requireAuthenticatedUser(allowAnonymous: Bool = false) throws -> SocialAuthUser {
        guard let user = currentUser else {
            throw SocialError.unauthenticated
        }
        if !allowAnonymous && user.isAnonymous {
            throw SocialError.anonymousNotPermitted
        }
        return user
    }

    // MARK: - Private

    private func updateAuthState(_ newState: SocialAuthState) {
        guard authState != newState else { return }
        authState = newState
        for continuation in continuations.values {
            continuation.yield(newState)
        }
    }

    private func mapAuthError(_ error: Error) -> SocialError {
        if let social = error as? SocialError {
            return social
        }
        let nsError = error as NSError
        if nsError.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: nsError.code) {
            switch code {
            case .networkError:
                return .networkUnavailable
            case .tooManyRequests:
                return .rateLimited(retryAfterSeconds: nil)
            case .userNotFound:
                return .notFound("Account not found.")
            case .emailAlreadyInUse, .credentialAlreadyInUse:
                return .alreadyExists("An account with these credentials already exists.")
            case .requiresRecentLogin:
                return .permissionDenied("Please sign in again to complete this sensitive action.")
            default:
                break
            }
        }
        return .backendError(code: String(nsError.code), message: SocialLogger.redact(text: nsError.localizedDescription))
    }
}
