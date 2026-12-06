import Combine
import Foundation
@preconcurrency import FirebaseFirestore

/// Full private privacy configuration stored at `users/{uid}/private/settings`.
/// Extends `SocialPrivacySettings` with private-only controls (`allowListenAlong`,
/// `invisibleMode`, `readReceiptsEnabled`).
public struct SocialPrivatePrivacySettings: Codable, Sendable, Hashable {
    public static let currentSchemaVersion = 1

    public var profileVisibility: VisibilityScope
    public var listeningVisibility: VisibilityScope
    public var presenceVisibility: VisibilityScope
    public var friendshipPreference: VisibilityScope
    public var messagingPreference: VisibilityScope
    public var allowSessionInvitesFrom: VisibilityScope
    public var allowListenAlong: Bool
    public var invisibleMode: Bool
    public var readReceiptsEnabled: Bool
    public var allowTasteBlending: Bool
    public var allowNearbyDiscovery: Bool
    public var updatedAt: Date
    public var schemaVersion: Int

    public init(
        profileVisibility: VisibilityScope = .friendsOnly,
        listeningVisibility: VisibilityScope = .friendsOnly,
        presenceVisibility: VisibilityScope = .friendsOnly,
        friendshipPreference: VisibilityScope = .everyone,
        messagingPreference: VisibilityScope = .friendsOnly,
        allowSessionInvitesFrom: VisibilityScope = .friendsOnly,
        allowListenAlong: Bool = true,
        invisibleMode: Bool = false,
        readReceiptsEnabled: Bool = true,
        allowTasteBlending: Bool = true,
        allowNearbyDiscovery: Bool = false,
        updatedAt: Date = Date(),
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.profileVisibility = profileVisibility
        self.listeningVisibility = listeningVisibility
        self.presenceVisibility = presenceVisibility
        self.friendshipPreference = friendshipPreference
        self.messagingPreference = messagingPreference
        self.allowSessionInvitesFrom = allowSessionInvitesFrom
        self.allowListenAlong = allowListenAlong
        self.invisibleMode = invisibleMode
        self.readReceiptsEnabled = readReceiptsEnabled
        self.allowTasteBlending = allowTasteBlending
        self.allowNearbyDiscovery = allowNearbyDiscovery
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    /// Projects the public-readable subset mirrored onto `users/{uid}.privacy`.
    public var publicSummary: SocialPrivacySettings {
        SocialPrivacySettings(
            profileVisibility: profileVisibility,
            listeningActivityVisibility: invisibleMode ? .nobody : listeningVisibility,
            presenceVisibility: invisibleMode ? .nobody : presenceVisibility,
            allowFriendRequestsFrom: friendshipPreference,
            allowDirectMessagesFrom: messagingPreference,
            allowSessionInvitesFrom: allowSessionInvitesFrom,
            allowTasteBlending: allowTasteBlending,
            allowNearbyDiscovery: allowNearbyDiscovery
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.profileVisibility = try c.decodeIfPresent(VisibilityScope.self, forKey: .profileVisibility) ?? .friendsOnly
        self.listeningVisibility = try c.decodeIfPresent(VisibilityScope.self, forKey: .listeningVisibility) ?? .friendsOnly
        self.presenceVisibility = try c.decodeIfPresent(VisibilityScope.self, forKey: .presenceVisibility) ?? .friendsOnly
        self.friendshipPreference = try c.decodeIfPresent(VisibilityScope.self, forKey: .friendshipPreference) ?? .everyone
        self.messagingPreference = try c.decodeIfPresent(VisibilityScope.self, forKey: .messagingPreference) ?? .friendsOnly
        self.allowSessionInvitesFrom = try c.decodeIfPresent(VisibilityScope.self, forKey: .allowSessionInvitesFrom) ?? .friendsOnly
        self.allowListenAlong = try c.decodeIfPresent(Bool.self, forKey: .allowListenAlong) ?? true
        self.invisibleMode = try c.decodeIfPresent(Bool.self, forKey: .invisibleMode) ?? false
        self.readReceiptsEnabled = try c.decodeIfPresent(Bool.self, forKey: .readReceiptsEnabled) ?? true
        self.allowTasteBlending = try c.decodeIfPresent(Bool.self, forKey: .allowTasteBlending) ?? true
        self.allowNearbyDiscovery = try c.decodeIfPresent(Bool.self, forKey: .allowNearbyDiscovery) ?? false
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Manages `users/{uid}/private/settings`, mirrors public visibility flags to `users/{uid}`,
/// and provides deterministic access-evaluation helpers.
@MainActor
public final class PrivacyService: ObservableObject {
    @Published public private(set) var settings: SocialPrivatePrivacySettings = SocialPrivatePrivacySettings()
    @Published public private(set) var isLoaded: Bool = false

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let cacheManager: SocialCacheManager
    private let diagnostics: SocialDiagnostics

    private static let listenerScope = "privacy:settings"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        cacheManager: SocialCacheManager,
        diagnostics: SocialDiagnostics = .shared
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.cacheManager = cacheManager
        self.diagnostics = diagnostics
    }

    // MARK: - Fetch & Observe

    /// Fetches `users/{uid}/private/settings` for the signed-in user, falling back to cache when offline.
    @discardableResult
    public func fetchSettings() async throws -> SocialPrivatePrivacySettings {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: true)
        let firestore = try bootstrap.firestore()
        let ref = privateSettingsDocument(in: firestore, uid: user.uid)

        do {
            let snapshot = try await ref.getDocument()
            await diagnostics.recordFirestoreRead()

            let resolved: SocialPrivatePrivacySettings
            if snapshot.exists {
                resolved = try FirestoreCodableHelpers.decode(SocialPrivatePrivacySettings.self, from: snapshot)
            } else {
                resolved = SocialPrivatePrivacySettings()
            }

            self.settings = resolved
            self.isLoaded = true
            try? await cacheManager.set(resolved, forKey: cacheKey(for: user.uid), ownerUserId: user.uid)
            return resolved
        } catch {
            if let cached = await cacheManager.get(SocialPrivatePrivacySettings.self, forKey: cacheKey(for: user.uid)) {
                self.settings = cached
                self.isLoaded = true
                return cached
            }
            throw mapError(error)
        }
    }

    /// Starts observing `users/{uid}/private/settings` under `ListenerRegistry`.
    public func observeSettings() async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: true)
        let firestore = try bootstrap.firestore()
        await listenerRegistry.removeScope(Self.listenerScope)

        let uid = user.uid
        let ref = privateSettingsDocument(in: firestore, uid: uid)
        let registration = ref.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Privacy settings listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            let decoded: SocialPrivatePrivacySettings?
            if let snapshot, snapshot.exists {
                decoded = try? FirestoreCodableHelpers.decode(SocialPrivatePrivacySettings.self, from: snapshot)
            } else {
                decoded = SocialPrivatePrivacySettings()
            }
            guard let decoded else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead()
                self.settings = decoded
                self.isLoaded = true
                try? await self.cacheManager.set(decoded, forKey: self.cacheKey(for: uid), ownerUserId: uid)
            }
        }

        await listenerRegistry.registerFirestoreListener(scope: Self.listenerScope, registration: registration)
    }

    /// Stops observing privacy settings.
    public func stopObserving() async {
        await listenerRegistry.removeScope(Self.listenerScope)
    }

    // MARK: - Update

    /// Persists updated privacy settings to `users/{uid}/private/settings` and mirrors
    /// the public subset onto `users/{uid}.privacy` atomically.
    @discardableResult
    public func updateSettings(_ newSettings: SocialPrivatePrivacySettings) async throws -> SocialPrivatePrivacySettings {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()

        var stamped = newSettings
        stamped.updatedAt = Date()

        let privateData = try FirestoreCodableHelpers.encodeToDictionary(stamped)
        let publicSummaryData = try FirestoreCodableHelpers.encodeToDictionary(stamped.publicSummary)

        let batch = firestore.batch()
        let privateRef = privateSettingsDocument(in: firestore, uid: user.uid)
        let userRef = firestore.collection("users").document(user.uid)

        batch.setData(privateData, forDocument: privateRef, merge: true)
        batch.setData(
            [
                "privacy": publicSummaryData,
                "updatedAt": FieldValue.serverTimestamp(),
            ],
            forDocument: userRef,
            merge: true
        )

        do {
            try await batch.commit()
            await diagnostics.recordFirestoreWrite(count: 2)
            self.settings = stamped
            self.isLoaded = true
            try? await cacheManager.set(stamped, forKey: cacheKey(for: user.uid), ownerUserId: user.uid)
            return stamped
        } catch {
            throw mapError(error)
        }
    }

    /// Mutates a subset of privacy fields and commits the updated document.
    @discardableResult
    public func modifySettings(_ mutate: (inout SocialPrivatePrivacySettings) -> Void) async throws -> SocialPrivatePrivacySettings {
        var copy = settings
        mutate(&copy)
        return try await updateSettings(copy)
    }

    // MARK: - Access Evaluation Helpers

    /// Evaluates whether a `VisibilityScope` permits `viewerId` to access `ownerId`'s resource.
    public nonisolated static func isAllowed(
        scope: VisibilityScope,
        viewerId: String?,
        ownerId: String,
        isFriend: Bool,
        isBlocked: Bool = false
    ) -> Bool {
        if isBlocked { return false }
        if let viewerId, viewerId == ownerId { return true }
        switch scope {
        case .everyone:
            return true
        case .friendsOnly:
            return isFriend
        case .nobody:
            return false
        }
    }

    public nonisolated static func canViewProfile(
        target: SocialUserProfile,
        viewerId: String?,
        isFriend: Bool,
        isBlocked: Bool = false
    ) -> Bool {
        isAllowed(
            scope: target.privacy.profileVisibility,
            viewerId: viewerId,
            ownerId: target.id,
            isFriend: isFriend,
            isBlocked: isBlocked
        )
    }

    public nonisolated static func canViewListeningActivity(
        target: SocialUserProfile,
        viewerId: String?,
        isFriend: Bool,
        isBlocked: Bool = false
    ) -> Bool {
        isAllowed(
            scope: target.privacy.listeningActivityVisibility,
            viewerId: viewerId,
            ownerId: target.id,
            isFriend: isFriend,
            isBlocked: isBlocked
        )
    }

    public nonisolated static func canViewPresence(
        target: SocialUserProfile,
        viewerId: String?,
        isFriend: Bool,
        isBlocked: Bool = false
    ) -> Bool {
        isAllowed(
            scope: target.privacy.presenceVisibility,
            viewerId: viewerId,
            ownerId: target.id,
            isFriend: isFriend,
            isBlocked: isBlocked
        )
    }

    public nonisolated static func canSendFriendRequest(
        to target: SocialUserProfile,
        from viewerId: String,
        isFriend: Bool,
        isBlocked: Bool = false
    ) -> Bool {
        guard viewerId != target.id, !isFriend, !isBlocked else { return false }
        return target.privacy.allowFriendRequestsFrom == .everyone
    }

    public nonisolated static func canSendDirectMessage(
        to target: SocialUserProfile,
        from viewerId: String,
        isFriend: Bool,
        isBlocked: Bool = false
    ) -> Bool {
        guard viewerId != target.id else { return false }
        return isAllowed(
            scope: target.privacy.allowDirectMessagesFrom,
            viewerId: viewerId,
            ownerId: target.id,
            isFriend: isFriend,
            isBlocked: isBlocked
        )
    }

    public nonisolated static func canListenAlong(
        with target: SocialUserProfile,
        privateSettings: SocialPrivatePrivacySettings? = nil,
        viewerId: String?,
        isFriend: Bool,
        isBlocked: Bool = false
    ) -> Bool {
        if let privateSettings, (!privateSettings.allowListenAlong || privateSettings.invisibleMode) {
            return false
        }
        return canViewListeningActivity(
            target: target,
            viewerId: viewerId,
            isFriend: isFriend,
            isBlocked: isBlocked
        )
    }

    // MARK: - Private

    private func privateSettingsDocument(in firestore: Firestore, uid: String) -> DocumentReference {
        firestore
            .collection("users")
            .document(uid)
            .collection("private")
            .document("settings")
    }

    private func cacheKey(for uid: String) -> String {
        "privacy.settings.\(uid)"
    }

    private func mapError(_ error: Error) -> SocialError {
        if let social = error as? SocialError { return social }
        let nsError = error as NSError
        return .backendError(code: String(nsError.code), message: SocialLogger.redact(text: nsError.localizedDescription))
    }
}
