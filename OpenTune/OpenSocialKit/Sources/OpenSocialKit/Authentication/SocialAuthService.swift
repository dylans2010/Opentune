import CryptoKit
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

    /// Bridges an Auth0 ID token into Firebase Auth on the free Spark plan (no Cloud Functions).
    /// Decodes the Auth0 JWT payload locally and derives a deterministic Email/Password bridge identity.
    public func signInWithAuth0IDToken(_ idToken: String) async throws -> SocialAuthUser {
        let trimmed = idToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SocialError.invalidPayload("Auth0 ID token must not be empty.")
        }
        let claims = try Self.decodeAuth0JWTPayload(trimmed)
        guard let bridgeKey = claims.bridgeKey, bridgeKey.count >= 32 else {
            throw SocialError.invalidPayload("Auth0 ID token is missing the OpenTune bridge key. Make sure the 'OpenTune Firebase Bridge Key' Auth0 Action is deployed and bound to the Login flow.")
        }
        let credentials = Self.deriveAuth0SparkBridgeCredentials(subject: claims.sub, bridgeKey: bridgeKey)

        let auth = try bootstrap.auth()
        isBusy = true
        defer { isBusy = false }

        do {
            let firebaseUser: User
            do {
                let result = try await auth.signIn(withEmail: credentials.email, password: credentials.password)
                firebaseUser = result.user
            } catch let signInError as NSError {
                let code = AuthErrorCode(rawValue: signInError.code)
                let shouldTryCreate = signInError.domain == AuthErrorDomain && (
                    code == .userNotFound || code == .invalidCredential || code == .wrongPassword
                )
                guard shouldTryCreate else {
                    throw signInError
                }
                do {
                    let created = try await auth.createUser(withEmail: credentials.email, password: credentials.password)
                    firebaseUser = created.user
                } catch let createError as NSError {
                    if createError.domain == AuthErrorDomain,
                       AuthErrorCode(rawValue: createError.code) == .emailAlreadyInUse {
                        throw signInError
                    }
                    throw createError
                }
            }

            let desiredName = claims.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let desiredPhoto = claims.picture.flatMap(URL.init(string:))
            let needsNameUpdate = (firebaseUser.displayName?.isEmpty ?? true) && !(desiredName?.isEmpty ?? true)
            let needsPhotoUpdate = firebaseUser.photoURL == nil && desiredPhoto != nil

            if needsNameUpdate || needsPhotoUpdate {
                let changeRequest = firebaseUser.createProfileChangeRequest()
                if needsNameUpdate, let desiredName {
                    changeRequest.displayName = desiredName
                }
                if needsPhotoUpdate, let desiredPhoto {
                    changeRequest.photoURL = desiredPhoto
                }
                try? await changeRequest.commitChanges()
            }

            var user = SocialAuthUser(firebaseUser: firebaseUser)
            if (user.displayName?.isEmpty ?? true), let desiredName, !desiredName.isEmpty {
                user.displayName = desiredName
            }
            if user.photoURL == nil, let desiredPhoto {
                user.photoURL = desiredPhoto
            }
            if let claimEmail = claims.email, !claimEmail.isEmpty {
                user.email = claimEmail
            }
            try? keychain.setString(user.uid, forKey: Self.lastUserIdKey)
            updateAuthState(.signedIn(user))
            SocialLogger.auth.info("Signed in via Auth0 Spark bridge: \(SocialLogger.redact(userId: user.uid), privacy: .public)")
            return user
        } catch {
            throw mapAuthError(error)
        }
    }

    /// Signs in with email and password.
    public func signIn(email: String, password: String) async throws -> SocialAuthUser {
        let auth = try bootstrap.auth()
        isBusy = true
        defer { isBusy = false }

        do {
            let result = try await auth.signIn(withEmail: email, password: password)
            let user = SocialAuthUser(firebaseUser: result.user)
            try? keychain.setString(user.uid, forKey: Self.lastUserIdKey)
            updateAuthState(.signedIn(user))
            return user
        } catch {
            throw mapAuthError(error)
        }
    }

    /// Creates a new account with email and password.
    public func signUp(email: String, password: String, displayName: String? = nil) async throws -> SocialAuthUser {
        let auth = try bootstrap.auth()
        isBusy = true
        defer { isBusy = false }

        do {
            let result = try await auth.createUser(withEmail: email, password: password)
            if let displayName, !displayName.isEmpty {
                let changeRequest = result.user.createProfileChangeRequest()
                changeRequest.displayName = displayName
                try await changeRequest.commitChanges()
            }
            let user = SocialAuthUser(firebaseUser: result.user)
            try? keychain.setString(user.uid, forKey: Self.lastUserIdKey)
            updateAuthState(.signedIn(user))
            return user
        } catch {
            throw mapAuthError(error)
        }
    }

    /// Sends a password reset email.
    public func sendPasswordReset(email: String) async throws {
        let auth = try bootstrap.auth()
        do {
            try await auth.sendPasswordReset(withEmail: email)
        } catch {
            throw mapAuthError(error)
        }
    }

    /// Signs in anonymously for temporary guest listening sessions.
    public func signInAnonymously() async throws -> SocialAuthUser {
        let auth = try bootstrap.auth()
        isBusy = true
        defer { isBusy = false }

        do {
            let result = try await auth.signInAnonymously()
            let user = SocialAuthUser(firebaseUser: result.user)
            try? keychain.setString(user.uid, forKey: Self.lastUserIdKey)
            updateAuthState(.signedIn(user))
            return user
        } catch {
            throw mapAuthError(error)
        }
    }

    /// Links the current anonymous account to an email & password credential.
    public func linkAnonymousAccount(email: String, password: String) async throws -> SocialAuthUser {
        let auth = try bootstrap.auth()
        guard let currentFirebaseUser = auth.currentUser else {
            throw SocialError.unauthenticated
        }
        isBusy = true
        defer { isBusy = false }

        let credential = EmailAuthProvider.credential(withEmail: email, password: password)
        do {
            let result = try await currentFirebaseUser.link(with: credential)
            let user = SocialAuthUser(firebaseUser: result.user)
            updateAuthState(.signedIn(user))
            return user
        } catch {
            throw mapAuthError(error)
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

    internal struct Auth0JWTClaims: Sendable, Equatable {
        let sub: String
        let email: String?
        let name: String?
        let picture: String?
        /// HMAC of the Auth0 user id, minted by the Auth0 post-login Action with a secret that
        /// only Auth0 holds. It is the Firebase password, so it cannot be derived from public data.
        let bridgeKey: String?
    }

    internal struct Auth0SparkBridgeCredentials: Sendable, Equatable {
        let email: String
        let password: String
    }

    internal static func decodeAuth0JWTPayload(_ jwt: String) throws -> Auth0JWTClaims {
        let segments = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 else {
            throw SocialError.invalidPayload("Auth0 ID token is not a valid JWT.")
        }
        var base64 = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let payloadData = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            throw SocialError.invalidPayload("Auth0 ID token payload could not be decoded.")
        }
        guard let sub = json["sub"] as? String,
              !sub.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SocialError.invalidPayload("Auth0 ID token payload is missing a valid 'sub' claim.")
        }
        return Auth0JWTClaims(
            sub: sub,
            email: json["email"] as? String,
            name: json["name"] as? String,
            picture: json["picture"] as? String,
            bridgeKey: json["https://opentune.app/firebase_bridge_key"] as? String
        )
    }

    internal static func deriveAuth0SparkBridgeCredentials(subject: String, bridgeKey: String) -> Auth0SparkBridgeCredentials {
        let subDigest = SHA256.hash(data: Data(subject.utf8))
        let subHex = subDigest.map { String(format: "%02x", $0) }.joined()
        let subHashPrefix24 = String(subHex.prefix(24))

        return Auth0SparkBridgeCredentials(
            email: "auth0.\(subHashPrefix24)@accounts.opentune.app",
            password: bridgeKey
        )
    }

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
