import Combine
import Foundation
@preconcurrency import FirebaseDatabase

/// Manages real-time user presence in RTDB at `presence/{uid}` with `onDisconnectUpdateValues` cleanup
/// and strictly scoped friend-only observation (never a global presence listener).
@MainActor
public final class PresenceService: ObservableObject {
    @Published public private(set) var selfPresenceState: UserPresence.OnlineState = .offline
    @Published public private(set) var friendPresences: [String: UserPresence] = [:]

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let clockSync: ServerClockSync
    private let diagnostics: SocialDiagnostics
    private let privacyService: PrivacyService?
    private let moderationService: ModerationService?

    private var observedFriendIds: Set<String> = []
    private var lastListeningStatus: ListeningStatusSnapshot?

    private static let connectionScope = "foreground:presence:connected"
    private static let friendScopePrefix = "foreground:presence:friend:"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        clockSync: ServerClockSync,
        diagnostics: SocialDiagnostics = .shared,
        privacyService: PrivacyService? = nil,
        moderationService: ModerationService? = nil
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.clockSync = clockSync
        self.diagnostics = diagnostics
        self.privacyService = privacyService
        self.moderationService = moderationService
    }

    // MARK: - Self Presence Lifecycle

    /// Connects RTDB `.info/connected` so `presence/{uid}` automatically marks `.offline` on disconnect
    /// and sets `.online` while connected (respecting `invisibleMode`).
    public func goOnline(listeningStatus: ListeningStatusSnapshot? = nil) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: true)
        let database = try bootstrap.database()
        await listenerRegistry.removeScope(Self.connectionScope)

        if let listeningStatus {
            self.lastListeningStatus = listeningStatus
        }

        let uid = user.uid
        let connectedRef = database.reference(withPath: ".info/connected")
        let handle = connectedRef.observe(.value) { [weak self] snapshot in
            let isConnected = (snapshot.value as? Bool) ?? false
            Task { @MainActor [weak self] in
                guard let self, isConnected else { return }
                await self.publishConnectedState(for: uid)
            }
        }

        await listenerRegistry.registerDatabaseObserver(
            scope: Self.connectionScope,
            reference: connectedRef,
            handle: handle
        )

        await publishConnectedState(for: uid)
    }

    /// Updates the current user's listening status snapshot inside `presence/{uid}` without
    /// altering their online/away state.
    public func updateListeningStatus(_ status: ListeningStatusSnapshot?) async {
        self.lastListeningStatus = status
        guard let uid = authService.currentUser?.uid,
              bootstrap.state.isReady,
              let database = try? bootstrap.database() else {
            return
        }

        let isInvisible = privacyService?.settings.invisibleMode ?? false
        let listeningAllowed = (privacyService?.settings.listeningVisibility ?? .friendsOnly) != .nobody
        let effectiveStatus = (!isInvisible && listeningAllowed) ? status : nil

        let ref = database.reference(withPath: "presence/\(uid)")
        var payload: [String: Any] = [
            "lastSeenAtMs": ServerValue.timestamp(),
        ]
        if let effectiveStatus, let encoded = encodeListeningStatus(effectiveStatus) {
            payload["listeningStatus"] = encoded
        } else {
            payload["listeningStatus"] = NSNull()
        }

        do {
            try await ref.updateChildValues(payload)
            await diagnostics.recordRTDBWrite()
        } catch {
            SocialLogger.rtdb.error("Failed updating listening status: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
        }
    }

    /// Marks the current user `.away` when the app enters the background and tears down friend presence observers.
    public func handleBackground() async {
        await stopObservingAllFriends()
        await listenerRegistry.removeScope(Self.connectionScope)
        await setOnlineState(.away, clearListeningStatus: false)
    }

    /// Restores `.online` presence when the app returns to the foreground and re-subscribes to previously tracked friends.
    public func handleForeground() async {
        guard bootstrap.state.isReady, authService.currentUser != nil else { return }
        try? await goOnline(listeningStatus: lastListeningStatus)
        if !observedFriendIds.isEmpty {
            try? await observeFriends(Array(observedFriendIds))
        }
    }

    /// Marks the current user `.offline`, clears listening status, and tears down all presence observers on logout.
    public func handleLogout() async {
        await stopObservingAllFriends()
        await listenerRegistry.removeScope(Self.connectionScope)
        await setOnlineState(.offline, clearListeningStatus: true)
        observedFriendIds.removeAll()
        friendPresences.removeAll()
        lastListeningStatus = nil
    }

    // MARK: - Scoped Friend Presence Observation

    /// Observes presence only for the specified friend UIDs. Never attaches a root `presence/` listener.
    public func observeFriends(_ friendUserIds: [String]) async throws {
        _ = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let database = try bootstrap.database()

        let blocked = moderationService?.blockedUserIds ?? []
        let targetSet = Set(friendUserIds).subtracting(blocked)

        // Remove observers for UIDs no longer requested
        let toRemove = observedFriendIds.subtracting(targetSet)
        for uid in toRemove {
            await listenerRegistry.removeScope("\(Self.friendScopePrefix)\(uid)")
            friendPresences.removeValue(forKey: uid)
            observedFriendIds.remove(uid)
        }

        // Attach scoped observers for new UIDs
        let toAdd = targetSet.subtracting(observedFriendIds)
        for uid in toAdd {
            let ref = database.reference(withPath: "presence/\(uid)")
            let handle = ref.observe(.value) { [weak self] snapshot in
                let parsed = Self.parsePresence(userId: uid, value: snapshot.value)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.diagnostics.recordRTDBRead()
                    if self.moderationService?.isBlocked(uid) == true {
                        self.friendPresences.removeValue(forKey: uid)
                        return
                    }
                    self.friendPresences[uid] = parsed
                }
            }
            await listenerRegistry.registerDatabaseObserver(
                scope: "\(Self.friendScopePrefix)\(uid)",
                reference: ref,
                handle: handle
            )
            observedFriendIds.insert(uid)
        }
    }

    /// Stops observing a single friend's presence.
    public func stopObservingFriend(_ friendUserId: String) async {
        await listenerRegistry.removeScope("\(Self.friendScopePrefix)\(friendUserId)")
        observedFriendIds.remove(friendUserId)
        friendPresences.removeValue(forKey: friendUserId)
    }

    /// Stops observing all friend presence nodes.
    public func stopObservingAllFriends() async {
        await listenerRegistry.removeScopes(withPrefix: Self.friendScopePrefix)
        friendPresences.removeAll()
    }

    // MARK: - Private

    private func publishConnectedState(for uid: String) async {
        guard let database = try? bootstrap.database() else { return }
        let ref = database.reference(withPath: "presence/\(uid)")

        let isInvisible = privacyService?.settings.invisibleMode ?? false
        let presenceHidden = (privacyService?.settings.presenceVisibility ?? .friendsOnly) == .nobody
        let targetState: UserPresence.OnlineState = (isInvisible || presenceHidden) ? .offline : .online

        let disconnectPayload: [String: Any] = [
            "userId": uid,
            "state": UserPresence.OnlineState.offline.rawValue,
            "lastSeenAtMs": ServerValue.timestamp(),
            "listeningStatus": NSNull(),
            "schemaVersion": UserPresence.currentSchemaVersion,
        ]

        do {
            try await ref.onDisconnectUpdateChildValues(disconnectPayload)

            var activePayload: [String: Any] = [
                "userId": uid,
                "state": targetState.rawValue,
                "lastSeenAtMs": ServerValue.timestamp(),
                "schemaVersion": UserPresence.currentSchemaVersion,
            ]
            let listeningAllowed = !isInvisible && ((privacyService?.settings.listeningVisibility ?? .friendsOnly) != .nobody)
            if listeningAllowed, let status = lastListeningStatus, let encoded = encodeListeningStatus(status) {
                activePayload["listeningStatus"] = encoded
            } else {
                activePayload["listeningStatus"] = NSNull()
            }

            try await ref.updateChildValues(activePayload)
            await diagnostics.recordRTDBWrite()
            self.selfPresenceState = targetState
        } catch {
            SocialLogger.rtdb.error("Failed publishing presence state: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
        }
    }

    private func setOnlineState(_ state: UserPresence.OnlineState, clearListeningStatus: Bool) async {
        guard let uid = authService.currentUser?.uid,
              bootstrap.state.isReady,
              let database = try? bootstrap.database() else {
            self.selfPresenceState = state
            return
        }

        let isInvisible = privacyService?.settings.invisibleMode ?? false
        let effectiveState: UserPresence.OnlineState = isInvisible ? .offline : state
        let ref = database.reference(withPath: "presence/\(uid)")
        var payload: [String: Any] = [
            "userId": uid,
            "state": effectiveState.rawValue,
            "lastSeenAtMs": ServerValue.timestamp(),
            "schemaVersion": UserPresence.currentSchemaVersion,
        ]
        if clearListeningStatus || isInvisible {
            payload["listeningStatus"] = NSNull()
        }

        do {
            try await ref.updateChildValues(payload)
            await diagnostics.recordRTDBWrite()
        } catch {
            SocialLogger.rtdb.error("Failed updating presence state to \(effectiveState.rawValue, privacy: .public): \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
        }
        self.selfPresenceState = effectiveState
    }

    private func encodeListeningStatus(_ status: ListeningStatusSnapshot) -> [String: Any]? {
        let encoder = FirestoreCodableHelpers.makeJSONEncoder()
        guard let data = try? encoder.encode(status),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    private nonisolated static func parsePresence(userId: String, value: Any?) -> UserPresence {
        guard let dict = value as? [String: Any] else {
            return UserPresence(userId: userId, state: .offline, lastSeenAtMs: 0)
        }
        let stateRaw = dict["state"] as? String ?? UserPresence.OnlineState.offline.rawValue
        let state = UserPresence.OnlineState(rawValue: stateRaw) ?? .offline
        let lastSeenMs = (dict["lastSeenAtMs"] as? NSNumber)?.int64Value ?? 0

        var listeningStatus: ListeningStatusSnapshot?
        if let listeningDict = dict["listeningStatus"] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: listeningDict),
           let decoded = try? FirestoreCodableHelpers.makeJSONDecoder().decode(ListeningStatusSnapshot.self, from: data) {
            listeningStatus = decoded
        }

        return UserPresence(
            userId: userId,
            state: state,
            lastSeenAtMs: lastSeenMs,
            listeningStatus: listeningStatus
        )
    }
}
