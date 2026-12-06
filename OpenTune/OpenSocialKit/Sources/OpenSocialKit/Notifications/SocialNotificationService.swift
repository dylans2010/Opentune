import Combine
import Foundation
@preconcurrency import FirebaseFirestore
@preconcurrency import FirebaseMessaging

/// Manages in-app social notifications (`notifications/{uid}/items`), read state updates,
/// APNs/FCM token registration in `users/{uid}/private/fcmTokens`, and notification-tap
/// routing to `SocialDeepLink`.
@MainActor
public final class SocialNotificationService: ObservableObject {
    @Published public private(set) var notifications: [SocialNotificationItem] = []
    @Published public private(set) var unreadCount: Int = 0
    @Published public private(set) var lastFCMToken: String?

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let diagnostics: SocialDiagnostics
    private let moderationService: ModerationService?
    private let deepLinkParser: SocialDeepLinkParser

    private static let notificationsScope = "notifications:items"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        diagnostics: SocialDiagnostics = .shared,
        moderationService: ModerationService? = nil,
        deepLinkParser: SocialDeepLinkParser = SocialDeepLinkParser()
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.diagnostics = diagnostics
        self.moderationService = moderationService
        self.deepLinkParser = deepLinkParser
    }

    // MARK: - Observe Notifications

    /// Starts observing `notifications/{uid}/items` with a bounded page size.
    public func observeNotifications(limit: Int = SocialQueryLimits.maxNotificationsPage) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        await listenerRegistry.removeScope(Self.notificationsScope)

        let boundedLimit = max(1, min(limit, SocialQueryLimits.maxNotificationsPage))
        let query = firestore
            .collection("notifications")
            .document(user.uid)
            .collection("items")
            .order(by: "createdAt", descending: true)
            .limit(to: boundedLimit)

        let registration = query.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Notifications listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }
            let items = docs.compactMap { try? FirestoreCodableHelpers.decode(SocialNotificationItem.self, from: $0) }
            let count = Int64(max(1, docs.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                let blocked = self.moderationService?.blockedUserIds ?? []
                let filtered = items.filter { item in
                    guard let actorId = item.actorUserId else { return true }
                    return !blocked.contains(actorId)
                }
                self.notifications = filtered
                self.unreadCount = filtered.reduce(into: 0) { acc, item in
                    if !item.isRead { acc += 1 }
                }
            }
        }

        await listenerRegistry.registerFirestoreListener(scope: Self.notificationsScope, registration: registration)
    }

    public func stopObserving() async {
        await listenerRegistry.removeScope(Self.notificationsScope)
    }

    // MARK: - Read State

    /// Marks a single notification item as read.
    public func markAsRead(notificationId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        try await firestore
            .collection("notifications")
            .document(user.uid)
            .collection("items")
            .document(notificationId)
            .updateData(["isRead": true])
        await diagnostics.recordFirestoreWrite()
    }

    /// Marks all currently loaded unread notifications as read in a single Firestore batch.
    public func markAllAsRead() async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let unread = notifications.filter { !$0.isRead }
        guard !unread.isEmpty else { return }

        let firestore = try bootstrap.firestore()
        let batch = firestore.batch()
        let itemsCollection = firestore.collection("notifications").document(user.uid).collection("items")

        for item in unread {
            batch.updateData(["isRead": true], forDocument: itemsCollection.document(item.id))
        }
        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: Int64(unread.count))
    }

    // MARK: - APNs & FCM Token Registration

    /// Forwards the raw APNs device token to `FirebaseMessaging`, fetches the current FCM token,
    /// and registers it under `users/{uid}/private/fcmTokens`.
    public func registerAPNsDeviceToken(_ deviceToken: Data, deviceId: String = "default") async throws {
        try bootstrap.requireConfigured()
        Messaging.messaging().apnsToken = deviceToken
        try await refreshAndRegisterFCMToken(deviceId: deviceId)
    }

    /// Fetches the current FCM registration token from `FirebaseMessaging` and persists it to
    /// `users/{uid}/private/fcmTokens`.
    @discardableResult
    public func refreshAndRegisterFCMToken(deviceId: String = "default") async throws -> String {
        try bootstrap.requireConfigured()
        let token = try await Messaging.messaging().token()
        try await registerFCMToken(token, deviceId: deviceId)
        return token
    }

    /// Persists an explicit FCM registration token (e.g., from `MessagingDelegate.messaging(_:didReceiveRegistrationToken:)`)
    /// into `users/{uid}/private/fcmTokens`.
    public func registerFCMToken(_ token: String, deviceId: String = "default") async throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SocialError.invalidPayload("FCM token cannot be empty.")
        }
        self.lastFCMToken = trimmed

        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let ref = firestore
            .collection("users")
            .document(user.uid)
            .collection("private")
            .document("fcmTokens")

        #if os(iOS)
        let platform = "ios"
        #elseif os(macOS)
        let platform = "macos"
        #else
        let platform = "apple"
        #endif

        try await ref.setData(
            [
                "tokens": [
                    deviceId: [
                        "token": trimmed,
                        "platform": platform,
                        "updatedAt": FieldValue.serverTimestamp(),
                    ],
                ],
                "updatedAt": FieldValue.serverTimestamp(),
            ],
            merge: true
        )
        await diagnostics.recordFirestoreWrite()
    }

    /// Removes this device's FCM token from `users/{uid}/private/fcmTokens` (e.g., on logout).
    public func unregisterFCMToken(deviceId: String = "default") async {
        guard let uid = authService.currentUser?.uid,
              bootstrap.state.isReady,
              let firestore = try? bootstrap.firestore() else {
            return
        }
        let ref = firestore
            .collection("users")
            .document(uid)
            .collection("private")
            .document("fcmTokens")
        do {
            try await ref.updateData([
                "tokens.\(deviceId)": FieldValue.delete(),
                "updatedAt": FieldValue.serverTimestamp(),
            ])
            await diagnostics.recordFirestoreWrite()
        } catch {
            SocialLogger.firestore.debug("FCM token removal skipped: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
        }
    }

    // MARK: - Notification Tap Routing

    /// Routes an in-app `SocialNotificationItem` to its corresponding `SocialDeepLink`.
    public func deepLink(for item: SocialNotificationItem) -> SocialDeepLink {
        switch item.category {
        case .friendRequest:
            return .friendRequests
        case .friendAccepted:
            if let actorId = item.actorUserId, !actorId.isEmpty {
                return .profile(identifier: actorId, isUsername: false)
            }
            return .friendRequests
        case .message:
            if let conversationId = item.targetId, !conversationId.isEmpty {
                return .conversation(conversationId: conversationId)
            }
            return .notifications
        case .invitation:
            if let tokenOrId = item.targetId, !tokenOrId.isEmpty {
                return .invitation(token: tokenOrId)
            }
            return .notifications
        case .playlistUpdated:
            if let playlistId = item.targetId, !playlistId.isEmpty {
                return .collaborativePlaylist(playlistId: playlistId)
            }
            return .notifications
        case .blendReady:
            if let blendId = item.targetId, !blendId.isEmpty {
                return .blend(blendId: blendId)
            }
            return .notifications
        case .system:
            return .notifications
        }
    }

    /// Parses a push notification `userInfo` dictionary into a `SocialDeepLink`.
    public func deepLink(fromPushUserInfo userInfo: [AnyHashable: Any]) -> SocialDeepLink? {
        if let urlString = userInfo["deepLinkURL"] as? String ?? userInfo["url"] as? String,
           let url = URL(string: urlString),
           let parsed = deepLinkParser.parse(url) {
            return parsed
        }

        let categoryRaw = userInfo["category"] as? String ?? ""
        let targetId = userInfo["targetId"] as? String
        let actorId = userInfo["actorUserId"] as? String

        if let category = SocialNotificationItem.Category(rawValue: categoryRaw) {
            let synthetic = SocialNotificationItem(
                recipientUserId: "",
                actorUserId: actorId,
                category: category,
                title: "",
                body: "",
                targetId: targetId
            )
            return deepLink(for: synthetic)
        }
        return nil
    }
}
