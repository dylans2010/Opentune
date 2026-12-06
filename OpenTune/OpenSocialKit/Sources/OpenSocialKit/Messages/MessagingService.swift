import Combine
import Foundation
@preconcurrency import FirebaseDatabase
@preconcurrency import FirebaseFirestore

/// All structured message kinds supported by `MessagingService`.
public enum StructuredMessageKind: String, Codable, Sendable, Hashable, CaseIterable {
    case text
    case song
    case album
    case artist
    case playlist
    case blendInvite
    case sharedPlaylistInvite
    case roomInvite
    case collabPlaylistInvite
    case groupDiscoveryInvite
    case image

    /// Maps into the canonical Phase A `MessageType` for `SocialMessage`.
    public var canonicalMessageType: MessageType {
        switch self {
        case .text, .image:
            return .text
        case .song, .album, .artist:
            return .trackShare
        case .playlist:
            return .playlistShare
        case .blendInvite:
            return .blendInvite
        case .sharedPlaylistInvite, .roomInvite, .collabPlaylistInvite, .groupDiscoveryInvite:
            return .sessionInvite
        }
    }
}

/// Outgoing message draft supporting all structured content types, replies, and offline queueing.
public struct OutgoingMessageDraft: Sendable, Hashable {
    public var clientMessageId: String
    public var kind: StructuredMessageKind
    public var text: String?
    public var track: SocialTrackRef?
    public var entityId: String?
    public var entityTitle: String?
    public var invitationId: String?
    public var deepLinkURL: URL?
    public var imageURL: URL?
    public var replyToMessageId: String?

    public init(
        clientMessageId: String = UUID().uuidString,
        kind: StructuredMessageKind,
        text: String? = nil,
        track: SocialTrackRef? = nil,
        entityId: String? = nil,
        entityTitle: String? = nil,
        invitationId: String? = nil,
        deepLinkURL: URL? = nil,
        imageURL: URL? = nil,
        replyToMessageId: String? = nil
    ) {
        self.clientMessageId = clientMessageId
        self.kind = kind
        self.text = text
        self.track = track
        self.entityId = entityId
        self.entityTitle = entityTitle
        self.invitationId = invitationId
        self.deepLinkURL = deepLinkURL
        self.imageURL = imageURL
        self.replyToMessageId = replyToMessageId
    }
}

/// Result of a bounded cursor-based message history page fetch.
public struct MessagePageResult: Sendable, Hashable {
    public var messages: [SocialMessage]
    public var hasMore: Bool
    public var oldestMessageId: String?

    public init(messages: [SocialMessage], hasMore: Bool, oldestMessageId: String? = nil) {
        self.messages = messages
        self.hasMore = hasMore
        self.oldestMessageId = oldestMessageId
    }
}

/// Direct & group messaging service with bounded cursor pagination, active-conversation-only
/// live observation, offline outbox retry, structured music shares/invites, reactions, replies,
/// edits, soft deletes, read receipts, mute/archive, message requests, group administration,
/// and debounced RTDB typing indicators.
@MainActor
public final class MessagingService: ObservableObject {
    public static let defaultPageSize = 40
    public static let maxImageBytes = 120_000 // 120 KB inline Firestore data URL budget

    @Published public private(set) var conversations: [Conversation] = []
    @Published public private(set) var messageRequests: [Conversation] = []
    @Published public private(set) var archivedConversationIds: Set<String> = []
    @Published public private(set) var activeConversationId: String?
    @Published public private(set) var activeMessages: [SocialMessage] = []
    @Published public private(set) var pendingOutboxMessages: [SocialMessage] = []
    @Published public private(set) var typingUserIdsByConversation: [String: Set<String>] = [:]

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let localStore: SocialLocalStore
    private let diagnostics: SocialDiagnostics
    private let retryPolicy: RetryPolicy
    private let privacyService: PrivacyService?
    private let moderationService: ModerationService?

    private var paginationCursors: [String: DocumentSnapshot] = [:]
    private var typingDebounceTask: Task<Void, Never>?
    private var typingAutoClearTask: Task<Void, Never>?

    private static let conversationsScope = "messaging:conversations"
    private static let activeConversationScope = "foreground:messaging:activeConversation"
    private static let activeTypingScope = "foreground:messaging:activeTyping"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        localStore: SocialLocalStore,
        diagnostics: SocialDiagnostics = .shared,
        retryPolicy: RetryPolicy = .default,
        privacyService: PrivacyService? = nil,
        moderationService: ModerationService? = nil
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.localStore = localStore
        self.diagnostics = diagnostics
        self.retryPolicy = retryPolicy
        self.privacyService = privacyService
        self.moderationService = moderationService
    }

    // MARK: - Conversation List Observation

    /// Loads cached conversations & pending outbox and observes the user's conversation list.
    public func observeConversations() async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        await listenerRegistry.removeScope(Self.conversationsScope)

        let uid = user.uid
        if let cached = try? await localStore.loadConversations(for: uid), !cached.isEmpty {
            self.conversations = filterBlockedConversations(cached)
        }
        self.pendingOutboxMessages = (try? await localStore.loadPendingOutboxMessages(for: uid)) ?? []

        let query = firestore
            .collection("conversations")
            .whereField("memberIds", arrayContains: uid)
            .order(by: "updatedAt", descending: true)
            .limit(to: SocialQueryLimits.maxPageSize)

        let registration = query.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Conversations listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }

            var regular: [Conversation] = []
            var requests: [Conversation] = []
            var archived: Set<String> = []

            for doc in docs {
                guard let conversation = try? FirestoreCodableHelpers.decode(Conversation.self, from: doc) else {
                    continue
                }
                let data = doc.data()
                let pendingRequestIds = data["pendingRequestUserIds"] as? [String] ?? []
                let archivedBy = data["archivedByUserIds"] as? [String] ?? []
                if archivedBy.contains(uid) {
                    archived.insert(conversation.id)
                }
                if pendingRequestIds.contains(uid) {
                    requests.append(conversation)
                } else {
                    regular.append(conversation)
                }
            }

            let count = Int64(max(1, docs.count))
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                self.archivedConversationIds = archived
                self.conversations = self.filterBlockedConversations(regular)
                self.messageRequests = self.filterBlockedConversations(requests)
                try? await self.localStore.saveConversations(self.conversations, for: uid)
            }
        }

        await listenerRegistry.registerFirestoreListener(scope: Self.conversationsScope, registration: registration)
    }

    /// Stops observing the conversation list and any active conversation.
    public func stopObservingAll() async {
        await stopObservingActiveConversation()
        await listenerRegistry.removeScope(Self.conversationsScope)
    }

    // MARK: - Creating Conversations

    /// Creates or retrieves the canonical 1-to-1 direct conversation with `otherUserId`.
    @discardableResult
    public func createOrGetDirectConversation(
        with otherUserId: String,
        asMessageRequest: Bool = false
    ) async throws -> Conversation {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard otherUserId != user.uid else {
            throw SocialError.invalidPayload("Cannot create a direct conversation with yourself.")
        }
        try moderationService?.assertNotBlocked(otherUserId)

        let firestore = try bootstrap.firestore()
        let sortedIds = [user.uid, otherUserId].sorted()
        let conversationId = "dm_\(sortedIds[0])_\(sortedIds[1])"
        let ref = firestore.collection("conversations").document(conversationId)

        let existing = try await ref.getDocument()
        await diagnostics.recordFirestoreRead()
        if existing.exists, let decoded = try? FirestoreCodableHelpers.decode(Conversation.self, from: existing) {
            return decoded
        }

        let now = Date()
        let conversation = Conversation(
            id: conversationId,
            kind: .direct,
            memberIds: sortedIds,
            members: [
                ConversationMember(userId: user.uid, role: .owner, joinedAt: now),
                ConversationMember(userId: otherUserId, role: .member, joinedAt: now),
            ],
            createdAt: now,
            updatedAt: now
        )

        var encoded = try FirestoreCodableHelpers.encodeToDictionary(conversation)
        if asMessageRequest {
            encoded["pendingRequestUserIds"] = [otherUserId]
        }
        try await ref.setData(encoded, merge: false)
        await diagnostics.recordFirestoreWrite()
        return conversation
    }

    /// Creates a new group conversation with the specified title and initial members.
    @discardableResult
    public func createGroupConversation(
        title: String,
        memberUserIds: [String]
    ) async throws -> Conversation {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw SocialError.invalidPayload("Group conversation title cannot be empty.")
        }

        let blocked = moderationService?.blockedUserIds ?? []
        let filteredOthers = Array(Set(memberUserIds)).filter { $0 != user.uid && !blocked.contains($0) }
        guard !filteredOthers.isEmpty else {
            throw SocialError.invalidPayload("A group conversation requires at least one other member.")
        }

        let now = Date()
        let allIds = [user.uid] + filteredOthers
        let members = [ConversationMember(userId: user.uid, role: .owner, joinedAt: now)]
            + filteredOthers.map { ConversationMember(userId: $0, role: .member, joinedAt: now) }

        let conversation = Conversation(
            id: UUID().uuidString,
            kind: .group,
            title: trimmedTitle,
            memberIds: allIds,
            members: members,
            createdAt: now,
            updatedAt: now
        )

        let firestore = try bootstrap.firestore()
        let encoded = try FirestoreCodableHelpers.encodeToDictionary(conversation)
        try await firestore.collection("conversations").document(conversation.id).setData(encoded, merge: false)
        await diagnostics.recordFirestoreWrite()
        return conversation
    }

    // MARK: - Active Conversation Live Listener & Bounded Cursor Pagination

    /// Attaches a real-time listener for the single active conversation (page size 40) and its RTDB typing status.
    /// Automatically detaches any previously active conversation listener.
    public func openConversation(_ conversationId: String, pageSize: Int = MessagingService.defaultPageSize) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        await stopObservingActiveConversation()

        self.activeConversationId = conversationId
        self.paginationCursors.removeValue(forKey: conversationId)

        let boundedSize = max(1, min(pageSize, SocialQueryLimits.maxConversationMessagesPage))
        let uid = user.uid

        // Hydrate immediately from local store for instant offline display.
        if let cached = try? await localStore.loadMessages(conversationId: conversationId, for: uid) {
            self.activeMessages = mergeWithOutbox(serverMessages: cached, conversationId: conversationId)
        }

        let query = firestore
            .collection("conversations")
            .document(conversationId)
            .collection("messages")
            .order(by: "createdAt", descending: true)
            .limit(to: boundedSize)

        let registration = query.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Active conversation listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let docs = snapshot?.documents else { return }
            let decoded: [SocialMessage] = docs.compactMap { try? FirestoreCodableHelpers.decode(SocialMessage.self, from: $0) }
            let chronological = decoded.reversed()
            let count = Int64(max(1, docs.count))
            let oldestSnapshotBox = docs.last.map { UncheckedSendableBox($0) }

            Task { @MainActor [weak self] in
                guard let self, self.activeConversationId == conversationId else { return }
                await self.diagnostics.recordFirestoreRead(count: count)
                if let oldestSnapshot = oldestSnapshotBox?.value {
                    self.paginationCursors[conversationId] = oldestSnapshot
                }
                let filtered = self.moderationService?.filterMessages(Array(chronological)) ?? Array(chronological)
                let merged = self.mergeWithOutbox(serverMessages: filtered, conversationId: conversationId)
                self.activeMessages = merged
                try? await self.localStore.saveMessages(filtered, conversationId: conversationId, for: uid)
            }
        }

        await listenerRegistry.registerFirestoreListener(scope: Self.activeConversationScope, registration: registration)
        await observeTypingStatus(for: conversationId, currentUserId: uid)
    }

    /// Loads the next older page of messages using the stored Firestore cursor (default page size 40).
    public func loadOlderMessages(
        in conversationId: String,
        pageSize: Int = MessagingService.defaultPageSize
    ) async throws -> MessagePageResult {
        _ = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard let cursor = paginationCursors[conversationId] else {
            return MessagePageResult(messages: [], hasMore: false, oldestMessageId: activeMessages.first?.id)
        }

        let firestore = try bootstrap.firestore()
        let boundedSize = max(1, min(pageSize, SocialQueryLimits.maxConversationMessagesPage))

        let snapshot = try await firestore
            .collection("conversations")
            .document(conversationId)
            .collection("messages")
            .order(by: "createdAt", descending: true)
            .start(afterDocument: cursor)
            .limit(to: boundedSize)
            .getDocuments()

        await diagnostics.recordFirestoreRead(count: Int64(max(1, snapshot.documents.count)))

        let older: [SocialMessage] = snapshot.documents
            .compactMap { try? FirestoreCodableHelpers.decode(SocialMessage.self, from: $0) }
            .reversed()

        let filteredOlder = moderationService?.filterMessages(Array(older)) ?? Array(older)
        if let lastDoc = snapshot.documents.last {
            paginationCursors[conversationId] = lastDoc
        }

        if activeConversationId == conversationId, !filteredOlder.isEmpty {
            let existingIds = Set(activeMessages.map(\.id))
            let uniqueOlder = filteredOlder.filter { !existingIds.contains($0.id) }
            activeMessages = (uniqueOlder + activeMessages).sorted { $0.createdAt < $1.createdAt }
        }

        let hasMore = snapshot.documents.count == boundedSize
        return MessagePageResult(
            messages: filteredOlder,
            hasMore: hasMore,
            oldestMessageId: filteredOlder.first?.id
        )
    }

    /// Detaches the active conversation and typing listeners.
    public func stopObservingActiveConversation() async {
        if let activeId = activeConversationId {
            await clearTypingStatus(in: activeId)
        }
        typingDebounceTask?.cancel()
        typingAutoClearTask?.cancel()
        await listenerRegistry.removeScope(Self.activeConversationScope)
        await listenerRegistry.removeScope(Self.activeTypingScope)
        activeConversationId = nil
        activeMessages = []
    }

    // MARK: - Sending Messages & Offline Outbox Queue

    /// Composes a structured message, queues it in `SocialLocalStore` for offline durability,
    /// and commits it idempotently to Firestore using `draft.clientMessageId`.
    @discardableResult
    public func sendMessage(
        in conversationId: String,
        draft: OutgoingMessageDraft
    ) async throws -> SocialMessage {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)

        if draft.kind == .text {
            let trimmed = draft.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else {
                throw SocialError.invalidPayload("Text message cannot be empty.")
            }
        }

        let attachment = MessageAttachment(
            track: draft.track,
            playlistId: draft.entityId,
            playlistTitle: draft.entityTitle,
            invitationId: draft.invitationId,
            deepLinkURL: draft.deepLinkURL ?? draft.imageURL
        )
        let hasAttachment = attachment.track != nil
            || attachment.playlistId != nil
            || attachment.playlistTitle != nil
            || attachment.invitationId != nil
            || attachment.deepLinkURL != nil

        let pendingMessage = SocialMessage(
            id: draft.clientMessageId,
            conversationId: conversationId,
            senderId: user.uid,
            type: draft.kind.canonicalMessageType,
            text: draft.text,
            attachment: hasAttachment ? attachment : nil,
            replyToMessageId: draft.replyToMessageId,
            reactions: [:],
            createdAt: Date(),
            deliveryState: .pending
        )

        // Persist immediately in local outbox so offline composition survives app relaunch.
        try? await localStore.enqueueOutboxMessage(pendingMessage, for: user.uid)
        upsertOutboxLocally(pendingMessage)

        if activeConversationId == conversationId {
            activeMessages = mergeWithOutbox(serverMessages: activeMessages, conversationId: conversationId)
        }

        await clearTypingStatus(in: conversationId)

        do {
            let sent = try await commitMessageToFirestore(
                pendingMessage,
                structuredKind: draft.kind,
                imageURL: draft.imageURL
            )
            try? await localStore.removeOutboxMessage(id: sent.id, for: user.uid)
            pendingOutboxMessages.removeAll { $0.id == sent.id }
            return sent
        } catch {
            var failed = pendingMessage
            failed.deliveryState = .failed
            try? await localStore.enqueueOutboxMessage(failed, for: user.uid)
            upsertOutboxLocally(failed)
            throw mapError(error)
        }
    }

    /// Validates image bytes (<= 120 KB), encodes as a `data:<mime>;base64,...` URL directly in
    /// the message attachment (no Cloud Storage required), and sends an `.image` structured message.
    @discardableResult
    public func sendImageMessage(
        in conversationId: String,
        imageData: Data,
        caption: String? = nil,
        replyToMessageId: String? = nil
    ) async throws -> SocialMessage {
        _ = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard !imageData.isEmpty else {
            throw SocialError.invalidPayload("Image attachment data is empty.")
        }
        guard imageData.count <= Self.maxImageBytes else {
            throw SocialError.quotaExceeded("Image attachment exceeds the 120 KB limit.")
        }
        guard let mimeType = Self.detectImageMimeType(imageData) else {
            throw SocialError.invalidPayload("Unsupported image format. Only PNG, JPEG, WebP, HEIC, and GIF images are permitted.")
        }

        let messageId = UUID().uuidString
        let dataURLString = "data:\(mimeType);base64,\(imageData.base64EncodedString())"
        guard let url = URL(string: dataURLString) else {
            throw SocialError.encodingError("Failed to encode image attachment data URL.")
        }

        return try await sendMessage(
            in: conversationId,
            draft: OutgoingMessageDraft(
                clientMessageId: messageId,
                kind: .image,
                text: caption,
                imageURL: url,
                replyToMessageId: replyToMessageId
            )
        )
    }

    private static func detectImageMimeType(_ data: Data) -> String? {
        guard data.count >= 12 else { return nil }
        let bytes = [UInt8](data.prefix(12))

        if bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47,
           bytes[4] == 0x0D, bytes[5] == 0x0A, bytes[6] == 0x1A, bytes[7] == 0x0A {
            return "image/png"
        }
        if bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return "image/jpeg"
        }
        if bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 {
            return "image/gif"
        }
        if bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            return "image/webp"
        }
        if bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
            let brand = String(bytes: bytes[8...11], encoding: .ascii) ?? ""
            if ["heic", "heix", "hevc", "mif1", "msf1"].contains(brand) {
                return "image/heic"
            }
        }
        return nil
    }

    /// Flushes all pending/failed messages from `SocialLocalStore` idempotently using their client `messageID`.
    public func flushPendingOutbox() async {
        guard let uid = authService.currentUser?.uid, bootstrap.state.isReady else { return }
        let queued = (try? await localStore.loadPendingOutboxMessages(for: uid)) ?? []
        guard !queued.isEmpty else { return }

        for message in queued {
            do {
                let sent = try await commitMessageToFirestore(message, structuredKind: nil, imageURL: nil)
                try? await localStore.removeOutboxMessage(id: sent.id, for: uid)
                pendingOutboxMessages.removeAll { $0.id == sent.id }
            } catch {
                SocialLogger.firestore.warning("Outbox retry deferred for message \(message.id, privacy: .public): \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
            }
        }
    }

    // MARK: - Edit, Soft-Delete, Reactions & Read Receipts

    /// Edits the text of a message sent by the current user.
    public func editMessage(
        in conversationId: String,
        messageId: String,
        newText: String
    ) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SocialError.invalidPayload("Edited message text cannot be empty.")
        }

        let firestore = try bootstrap.firestore()
        let ref = messageDocument(in: firestore, conversationId: conversationId, messageId: messageId)
        let snap = try await ref.getDocument()
        await diagnostics.recordFirestoreRead()
        let existing = try FirestoreCodableHelpers.decode(SocialMessage.self, from: snap)
        guard existing.senderId == user.uid else {
            throw SocialError.permissionDenied("You can only edit your own messages.")
        }

        try await ref.updateData([
            "text": trimmed,
            "editedAt": FieldValue.serverTimestamp(),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    /// Soft-deletes a message (clears text/attachment and stamps `deletedAt`).
    public func softDeleteMessage(in conversationId: String, messageId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let ref = messageDocument(in: firestore, conversationId: conversationId, messageId: messageId)
        let snap = try await ref.getDocument()
        await diagnostics.recordFirestoreRead()
        let existing = try FirestoreCodableHelpers.decode(SocialMessage.self, from: snap)
        guard existing.senderId == user.uid else {
            throw SocialError.permissionDenied("You can only delete your own messages.")
        }

        try await ref.updateData([
            "text": FieldValue.delete(),
            "attachment": FieldValue.delete(),
            "deletedAt": FieldValue.serverTimestamp(),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    /// Toggles an emoji reaction for the signed-in user on a message.
    public func toggleReaction(
        emoji: String,
        in conversationId: String,
        messageId: String
    ) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard !emoji.isEmpty else {
            throw SocialError.invalidPayload("Reaction emoji cannot be empty.")
        }

        let firestore = try bootstrap.firestore()
        let ref = messageDocument(in: firestore, conversationId: conversationId, messageId: messageId)
        let snap = try await ref.getDocument()
        await diagnostics.recordFirestoreRead()
        let existing = try FirestoreCodableHelpers.decode(SocialMessage.self, from: snap)

        var reactions = existing.reactions
        var users = reactions[emoji] ?? []
        if let idx = users.firstIndex(of: user.uid) {
            users.remove(at: idx)
        } else {
            users.append(user.uid)
        }
        if users.isEmpty {
            reactions.removeValue(forKey: emoji)
        } else {
            reactions[emoji] = users
        }

        try await ref.updateData(["reactions": reactions])
        await diagnostics.recordFirestoreWrite()
    }

    /// Marks the conversation read up to `lastMessageId` if the user's privacy settings enable read receipts.
    public func markAsRead(conversationId: String, lastMessageId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let receiptsEnabled = privacyService?.settings.readReceiptsEnabled ?? true
        guard receiptsEnabled else { return }

        let firestore = try bootstrap.firestore()
        let ref = firestore.collection("conversations").document(conversationId)
        try await ref.setData(
            [
                "readReceipts": [
                    user.uid: [
                        "lastReadMessageId": lastMessageId,
                        "lastReadAt": FieldValue.serverTimestamp(),
                    ],
                ],
                "unreadCount": 0,
            ],
            merge: true
        )
        await diagnostics.recordFirestoreWrite()
    }

    // MARK: - Mute, Archive & Message Requests

    /// Mutes or unmutes notifications for `conversationId` for the signed-in user.
    public func setMuted(_ isMuted: Bool, for conversationId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let ref = firestore.collection("conversations").document(conversationId)

        let fieldValue: Any = isMuted
            ? FieldValue.arrayUnion([user.uid])
            : FieldValue.arrayRemove([user.uid])

        try await ref.updateData(["mutedByUserIds": fieldValue])
        await diagnostics.recordFirestoreWrite()
    }

    /// Archives or unarchives `conversationId` for the signed-in user.
    public func setArchived(_ isArchived: Bool, for conversationId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let ref = firestore.collection("conversations").document(conversationId)

        let fieldValue: Any = isArchived
            ? FieldValue.arrayUnion([user.uid])
            : FieldValue.arrayRemove([user.uid])

        try await ref.updateData(["archivedByUserIds": fieldValue])
        await diagnostics.recordFirestoreWrite()
    }

    /// Accepts a pending message request, moving the conversation into the primary inbox.
    public func acceptMessageRequest(conversationId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        try await firestore.collection("conversations").document(conversationId).updateData([
            "pendingRequestUserIds": FieldValue.arrayRemove([user.uid]),
            "updatedAt": FieldValue.serverTimestamp(),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    /// Declines a pending message request and removes the current user from the conversation.
    public func declineMessageRequest(conversationId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        try await firestore.collection("conversations").document(conversationId).updateData([
            "pendingRequestUserIds": FieldValue.arrayRemove([user.uid]),
            "memberIds": FieldValue.arrayRemove([user.uid]),
            "updatedAt": FieldValue.serverTimestamp(),
        ])
        await diagnostics.recordFirestoreWrite()
    }

    // MARK: - Group Admin & Member Management

    /// Adds a member to a group conversation (owner or admin only).
    public func addGroupMember(_ targetUserId: String, to conversationId: String) async throws {
        try moderationService?.assertNotBlocked(targetUserId)
        try await mutateGroupConversation(conversationId) { conversation, actorRole in
            guard actorRole == .owner || actorRole == .admin else {
                throw SocialError.permissionDenied("Only group admins or the owner can add members.")
            }
            if !conversation.memberIds.contains(targetUserId) {
                conversation.memberIds.append(targetUserId)
                conversation.members.append(ConversationMember(userId: targetUserId, role: .member, joinedAt: Date()))
            }
        }
    }

    /// Removes a member from a group conversation (self-leave or admin/owner kick).
    public func removeGroupMember(_ targetUserId: String, from conversationId: String) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        try await mutateGroupConversation(conversationId) { conversation, actorRole in
            let isSelf = targetUserId == user.uid
            if !isSelf {
                let targetRole = conversation.members.first(where: { $0.userId == targetUserId })?.role ?? .member
                guard actorRole == .owner || (actorRole == .admin && targetRole == .member) else {
                    throw SocialError.permissionDenied("Insufficient role to remove this member.")
                }
            }
            conversation.memberIds.removeAll { $0 == targetUserId }
            conversation.members.removeAll { $0.userId == targetUserId }
        }
    }

    /// Promotes or demotes a member's role in a group conversation (owner only).
    public func updateGroupMemberRole(
        _ targetUserId: String,
        role newRole: ConversationMember.Role,
        in conversationId: String
    ) async throws {
        try await mutateGroupConversation(conversationId) { conversation, actorRole in
            guard actorRole == .owner else {
                throw SocialError.permissionDenied("Only the group owner can change member roles.")
            }
            guard let index = conversation.members.firstIndex(where: { $0.userId == targetUserId }) else {
                throw SocialError.notFound("Member not found in group.")
            }
            conversation.members[index].role = newRole
        }
    }

    /// Renames a group conversation (owner or admin only).
    public func renameGroupConversation(_ conversationId: String, newTitle: String) async throws {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SocialError.invalidPayload("Group title cannot be empty.")
        }
        try await mutateGroupConversation(conversationId) { conversation, actorRole in
            guard actorRole == .owner || actorRole == .admin else {
                throw SocialError.permissionDenied("Only group admins or the owner can rename the group.")
            }
            conversation.title = trimmed
        }
    }

    // MARK: - RTDB Typing Status (Debounced + Auto-Clear)

    /// Signals that the current user is typing in `conversationId` with 300ms debounce and 5s auto-clear.
    public func setTyping(_ isTyping: Bool, in conversationId: String) {
        typingDebounceTask?.cancel()
        typingAutoClearTask?.cancel()

        if !isTyping {
            Task { @MainActor [weak self] in
                await self?.clearTypingStatus(in: conversationId)
            }
            return
        }

        typingDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.writeTypingStatus(true, in: conversationId)
        }

        typingAutoClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.clearTypingStatus(in: conversationId)
        }
    }

    // MARK: - Private

    private func commitMessageToFirestore(
        _ message: SocialMessage,
        structuredKind: StructuredMessageKind?,
        imageURL: URL?
    ) async throws -> SocialMessage {
        let firestore = try bootstrap.firestore()
        var committed = message
        committed.deliveryState = .sent

        var encoded = try FirestoreCodableHelpers.encodeToDictionary(committed)
        if let structuredKind {
            encoded["structuredKind"] = structuredKind.rawValue
        }
        if let imageURL {
            encoded["imageURL"] = imageURL.absoluteString
        }

        let preview = previewText(for: committed, structuredKind: structuredKind)
        let messageRef = messageDocument(in: firestore, conversationId: message.conversationId, messageId: message.id)
        let conversationRef = firestore.collection("conversations").document(message.conversationId)

        let batch = firestore.batch()
        batch.setData(encoded, forDocument: messageRef, merge: true)
        batch.setData(
            [
                "lastMessagePreview": preview,
                "lastMessageAt": FieldValue.serverTimestamp(),
                "lastMessageSenderId": message.senderId,
                "updatedAt": FieldValue.serverTimestamp(),
            ],
            forDocument: conversationRef,
            merge: true
        )

        var attempt = 0
        var lastError: Error?
        while attempt < retryPolicy.maxAttempts {
            try Task.checkCancellation()
            attempt += 1
            do {
                try await batch.commit()
                await diagnostics.recordFirestoreWrite(count: 2)
                return committed
            } catch is CancellationError {
                throw SocialError.cancelled
            } catch {
                lastError = error
                guard attempt < retryPolicy.maxAttempts, RetryPolicy.defaultShouldRetry(error) else {
                    throw error
                }
                let sleepSeconds = retryPolicy.delay(forAttempt: attempt)
                try await Task.sleep(nanoseconds: UInt64(sleepSeconds * 1_000_000_000))
            }
        }
        throw lastError ?? SocialError.networkUnavailable
    }

    private func mutateGroupConversation(
        _ conversationId: String,
        mutation: (inout Conversation, ConversationMember.Role) throws -> Void
    ) async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let firestore = try bootstrap.firestore()
        let ref = firestore.collection("conversations").document(conversationId)

        let snapshot = try await ref.getDocument()
        await diagnostics.recordFirestoreRead()
        var conversation = try FirestoreCodableHelpers.decode(Conversation.self, from: snapshot)
        guard conversation.kind == .group else {
            throw SocialError.invalidPayload("Operation is only supported for group conversations.")
        }
        guard let actorMember = conversation.members.first(where: { $0.userId == user.uid }) else {
            throw SocialError.permissionDenied("You are not a member of this group.")
        }

        try mutation(&conversation, actorMember.role)
        conversation.updatedAt = Date()

        let encoded = try FirestoreCodableHelpers.encodeToDictionary(conversation)
        try await ref.setData(encoded, merge: true)
        await diagnostics.recordFirestoreWrite()
    }

    private func observeTypingStatus(for conversationId: String, currentUserId: String) async {
        guard bootstrap.state.isReady, let database = try? bootstrap.database() else { return }
        let ref = database.reference(withPath: "typingStatus/\(conversationId)")
        let handle = ref.observe(.value) { [weak self] snapshot in
            var activeTypers: Set<String> = []
            if let dict = snapshot.value as? [String: Any] {
                for (uid, value) in dict where uid != currentUserId {
                    if let flag = value as? Bool, flag {
                        activeTypers.insert(uid)
                    } else if let info = value as? [String: Any], (info["isTyping"] as? Bool) == true {
                        activeTypers.insert(uid)
                    }
                }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordRTDBRead()
                let blocked = self.moderationService?.blockedUserIds ?? []
                self.typingUserIdsByConversation[conversationId] = activeTypers.subtracting(blocked)
            }
        }
        await listenerRegistry.registerDatabaseObserver(
            scope: Self.activeTypingScope,
            reference: ref,
            handle: handle
        )
    }

    private func writeTypingStatus(_ isTyping: Bool, in conversationId: String) async {
        guard let uid = authService.currentUser?.uid,
              bootstrap.state.isReady,
              let database = try? bootstrap.database() else {
            return
        }
        let ref = database.reference(withPath: "typingStatus/\(conversationId)/\(uid)")
        do {
            if isTyping {
                try await ref.onDisconnectRemoveValue()
                try await ref.setValue([
                    "isTyping": true,
                    "updatedAtMs": ServerValue.timestamp(),
                ])
            } else {
                try await ref.removeValue()
            }
            await diagnostics.recordRTDBWrite()
        } catch {
            SocialLogger.rtdb.debug("Typing status write skipped: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
        }
    }

    private func clearTypingStatus(in conversationId: String) async {
        await writeTypingStatus(false, in: conversationId)
    }

    private func messageDocument(in firestore: Firestore, conversationId: String, messageId: String) -> DocumentReference {
        firestore
            .collection("conversations")
            .document(conversationId)
            .collection("messages")
            .document(messageId)
    }

    private func upsertOutboxLocally(_ message: SocialMessage) {
        pendingOutboxMessages.removeAll { $0.id == message.id }
        pendingOutboxMessages.append(message)
    }

    private func mergeWithOutbox(serverMessages: [SocialMessage], conversationId: String) -> [SocialMessage] {
        let serverIds = Set(serverMessages.map(\.id))
        let localOnly = pendingOutboxMessages.filter { $0.conversationId == conversationId && !serverIds.contains($0.id) }
        return (serverMessages + localOnly).sorted { $0.createdAt < $1.createdAt }
    }

    private func filterBlockedConversations(_ list: [Conversation]) -> [Conversation] {
        guard let blocked = moderationService?.blockedUserIds, !blocked.isEmpty else { return list }
        return list.filter { conversation in
            if conversation.kind == .direct {
                return !conversation.memberIds.contains(where: { blocked.contains($0) })
            }
            return true
        }
    }

    private func previewText(for message: SocialMessage, structuredKind: StructuredMessageKind?) -> String {
        if let text = message.text, !text.isEmpty {
            return String(text.prefix(120))
        }
        switch structuredKind {
        case .song: return "Shared a song"
        case .album: return "Shared an album"
        case .artist: return "Shared an artist"
        case .playlist: return "Shared a playlist"
        case .blendInvite: return "Sent a Blend invite"
        case .sharedPlaylistInvite: return "Sent a Shared Playlist invite"
        case .roomInvite: return "Sent a Music Room invite"
        case .collabPlaylistInvite: return "Sent a Collaborative Playlist invite"
        case .groupDiscoveryInvite: return "Sent a Group Discovery invite"
        case .image: return "Sent a photo"
        case .text, .none:
            return "Sent a message"
        }
    }

    private struct UncheckedSendableBox<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) {
            self.value = value
        }
    }

    private func mapError(_ error: Error) -> SocialError {
        if let social = error as? SocialError { return social }
        let nsError = error as NSError
        return .backendError(code: String(nsError.code), message: SocialLogger.redact(text: nsError.localizedDescription))
    }
}
