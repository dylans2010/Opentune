import Combine
import Foundation
@preconcurrency import FirebaseFirestore

public struct UserProfileUpdate: Sendable, Hashable {
    public var displayName: String?
    public var bio: String?
    public var favoriteGenres: [String]?
    public var avatarURL: URL?

    public init(
        displayName: String? = nil,
        bio: String? = nil,
        favoriteGenres: [String]? = nil,
        avatarURL: URL? = nil
    ) {
        self.displayName = displayName
        self.bio = bio
        self.favoriteGenres = favoriteGenres
        self.avatarURL = avatarURL
    }
}

@MainActor
public final class UserProfileService: ObservableObject {
    @Published public private(set) var currentProfile: SocialUserProfile?
    @Published public private(set) var observedProfiles: [String: SocialUserProfile] = [:]

    @Published public private(set) var pendingLocalEdits: [String: PendingProfileEdit] = [:]

    public static let maxAvatarBytes = 120_000

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let localStore: SocialLocalStore
    private let cacheManager: SocialCacheManager
    private let diagnostics: SocialDiagnostics
    private let moderationService: ModerationService?
    private let deepLinkParser: SocialDeepLinkParser
    private let profileDeduplicator = RequestDeduplicator<String, SocialUserProfile>()
    private var retryTasks: [String: Task<Void, Never>] = [:]

    private static let retryBackoff: [Duration] = [.seconds(1.5), .seconds(4), .seconds(10)]

    private static let currentProfileScope = "profile:current"
    private static let remoteProfileScopePrefix = "profile:user:"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        localStore: SocialLocalStore,
        cacheManager: SocialCacheManager,
        diagnostics: SocialDiagnostics = .shared,
        moderationService: ModerationService? = nil,
        deepLinkParser: SocialDeepLinkParser = SocialDeepLinkParser()
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.localStore = localStore
        self.cacheManager = cacheManager
        self.diagnostics = diagnostics
        self.moderationService = moderationService
        self.deepLinkParser = deepLinkParser
    }

    public func observeCurrentProfile() async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: true)
        let firestore = try bootstrap.firestore()
        await listenerRegistry.removeScope(Self.currentProfileScope)

        if let cached = await cacheManager.get(SocialUserProfile.self, forKey: cacheKey(for: user.uid)) {
            let merged = pendingLocalEdits[user.uid].map { applying($0, to: cached) } ?? cached
            self.currentProfile = merged
            self.observedProfiles[user.uid] = merged
        }
        resumePendingLocalEdit(for: user.uid)

        let uid = user.uid
        let ref = firestore.collection("users").document(uid)
        let registration = ref.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Current profile listener error: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let snapshot, snapshot.exists,
                  let decoded = try? FirestoreCodableHelpers.decode(SocialUserProfile.self, from: snapshot) else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead()
                let merged = self.pendingLocalEdits[uid].map { self.applying($0, to: decoded) } ?? decoded
                self.currentProfile = merged
                self.observedProfiles[uid] = merged
                try? await self.cacheManager.set(merged, forKey: self.cacheKey(for: uid), ownerUserId: uid)
                await self.persistProfileToLocalStore(merged, accountUid: uid)
            }
        }

        await listenerRegistry.registerFirestoreListener(scope: Self.currentProfileScope, registration: registration)
    }

    public func stopObservingCurrentProfile() async {
        await listenerRegistry.removeScope(Self.currentProfileScope)
    }

    public func fetchProfile(
        userId: String,
        isFriend: Bool = false,
        forceRefresh: Bool = false
    ) async throws -> SocialUserProfile {
        let viewerId = authService.currentUser?.uid
        if let moderationService, viewerId != userId, moderationService.isBlocked(userId) {
            throw SocialError.blocked(userId: userId)
        }

        if !forceRefresh, let cached = await cacheManager.get(SocialUserProfile.self, forKey: cacheKey(for: userId)) {
            try assertCanView(cached, viewerId: viewerId, isFriend: isFriend)
            observedProfiles[userId] = cached
            if viewerId == userId {
                currentProfile = pendingLocalEdits[userId].map { applying($0, to: cached) } ?? cached
            }
            return cached
        }

        let firestore = try bootstrap.firestore()
        let firestoreBox = UncheckedSendableBox(firestore)
        let profile = try await profileDeduplicator.run(key: userId) { [diagnostics] in
            let snapshot = try await firestoreBox.value.collection("users").document(userId).getDocument()
            await diagnostics.recordFirestoreRead()
            return try FirestoreCodableHelpers.decode(SocialUserProfile.self, from: snapshot)
        }

        try assertCanView(profile, viewerId: viewerId, isFriend: isFriend)
        observedProfiles[userId] = profile
        if viewerId == userId {
            currentProfile = pendingLocalEdits[userId].map { applying($0, to: profile) } ?? profile
        }
        try? await cacheManager.set(profile, forKey: cacheKey(for: userId), ownerUserId: userId)
        if let viewerId {
            await persistProfileToLocalStore(profile, accountUid: viewerId)
        }
        return profile
    }

    public func observeProfile(userId: String, isFriend: Bool = false) async throws {
        let viewerId = authService.currentUser?.uid
        if let moderationService, viewerId != userId, moderationService.isBlocked(userId) {
            throw SocialError.blocked(userId: userId)
        }

        let firestore = try bootstrap.firestore()
        let scope = "\(Self.remoteProfileScopePrefix)\(userId)"
        await listenerRegistry.removeScope(scope)

        let ref = firestore.collection("users").document(userId)
        let registration = ref.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Profile listener error for \(SocialLogger.redact(userId: userId), privacy: .public): \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let snapshot, snapshot.exists,
                  let decoded = try? FirestoreCodableHelpers.decode(SocialUserProfile.self, from: snapshot) else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.diagnostics.recordFirestoreRead()
                let isBlocked = self.moderationService?.isBlocked(userId) ?? false
                guard PrivacyService.canViewProfile(target: decoded, viewerId: viewerId, isFriend: isFriend, isBlocked: isBlocked) else {
                    self.observedProfiles.removeValue(forKey: userId)
                    return
                }
                self.observedProfiles[userId] = decoded
                try? await self.cacheManager.set(decoded, forKey: self.cacheKey(for: userId), ownerUserId: userId)
            }
        }

        await listenerRegistry.registerFirestoreListener(scope: scope, registration: registration)
    }

    public func stopObservingProfile(userId: String) async {
        await listenerRegistry.removeScope("\(Self.remoteProfileScopePrefix)\(userId)")
    }

    public func fetchProfiles(userIds: [String], friendIds: Set<String> = []) async throws -> [SocialUserProfile] {
        let viewerId = authService.currentUser?.uid
        let filteredIds = Array(Set(userIds)).filter { uid in
            guard viewerId != uid else { return true }
            return !(moderationService?.isBlocked(uid) ?? false)
        }
        guard !filteredIds.isEmpty else { return [] }

        let firestore = try bootstrap.firestore()
        var results: [SocialUserProfile] = []

        for chunk in FirestoreCodableHelpers.chunkedForInQuery(filteredIds) {
            let snapshot = try await firestore
                .collection("users")
                .whereField(FieldPath.documentID(), in: chunk)
                .getDocuments()
            await diagnostics.recordFirestoreRead(count: Int64(max(1, snapshot.documents.count)))

            for doc in snapshot.documents {
                guard let profile = try? FirestoreCodableHelpers.decode(SocialUserProfile.self, from: doc) else {
                    continue
                }
                let isFriend = friendIds.contains(profile.id)
                let isBlocked = moderationService?.isBlocked(profile.id) ?? false
                if PrivacyService.canViewProfile(target: profile, viewerId: viewerId, isFriend: isFriend, isBlocked: isBlocked) {
                    results.append(profile)
                    observedProfiles[profile.id] = profile
                    try? await cacheManager.set(profile, forKey: cacheKey(for: profile.id), ownerUserId: profile.id)
                }
            }
        }
        return results
    }

    @discardableResult
    public func createProfile(
        username: String,
        displayName: String,
        bio: String? = nil,
        favoriteGenres: [String] = [],
        privacy: SocialPrivacySettings = SocialPrivacySettings()
    ) async throws -> SocialUserProfile {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let normalizedUsername = try UsernameValidator.validate(username)
        let trimmedDisplayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDisplayName.isEmpty else {
            throw SocialError.invalidPayload("Display name cannot be empty.")
        }

        let reservedUsername = try await reserveUsername(normalizedUsername)

        let now = Date()
        let profile = SocialUserProfile(
            id: user.uid,
            username: reservedUsername,
            displayName: trimmedDisplayName,
            bio: bio?.trimmingCharacters(in: .whitespacesAndNewlines),
            avatarURL: user.photoURL,
            favoriteGenres: favoriteGenres,
            isAnonymous: user.isAnonymous,
            privacy: privacy,
            createdAt: now,
            updatedAt: now
        )

        let firestore = try bootstrap.firestore()
        let encoded = Self.profileDocument(profile)
        do {
            try await firestore.collection("users").document(user.uid).setData(encoded, merge: true)
            await diagnostics.recordFirestoreWrite()
            self.currentProfile = profile
            self.observedProfiles[user.uid] = profile
            try? await cacheManager.set(profile, forKey: cacheKey(for: user.uid), ownerUserId: user.uid)
            await persistProfileToLocalStore(profile, accountUid: user.uid)
            return profile
        } catch {
            var edit = PendingProfileEdit(
                uid: user.uid,
                displayName: trimmedDisplayName,
                bio: bio?.trimmingCharacters(in: .whitespacesAndNewlines),
                username: normalizedUsername,
                favoriteGenres: favoriteGenres,
                avatarURL: user.photoURL,
                isCreate: true
            )
            edit.lastAttemptAt = Date()
            _ = applyLocalEdit(edit, uid: user.uid)
            persistPendingEdit(edit, uid: user.uid)
            schedulePendingEditRetry(uid: user.uid)
            throw mapError(error)
        }
    }

    @discardableResult
    public func updateProfile(_ update: UserProfileUpdate) async throws -> SocialUserProfile {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        var edit = pendingLocalEdits[user.uid] ?? PendingProfileEdit(uid: user.uid)

        if let displayName = update.displayName {
            let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw SocialError.invalidPayload("Display name cannot be empty.")
            }
            edit.displayName = trimmed
        }
        if let bio = update.bio {
            edit.bio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let favoriteGenres = update.favoriteGenres {
            edit.favoriteGenres = favoriteGenres
        }
        if let avatarURL = update.avatarURL {
            edit.avatarURL = avatarURL
        }

        let optimistic = applyLocalEdit(edit, uid: user.uid)
        persistPendingEdit(edit, uid: user.uid)

        do {
            try await writePendingEdit(edit, uid: user.uid)
            await diagnostics.recordFirestoreWrite()
            clearPendingEdit(uid: user.uid)
            return (try? await fetchProfile(userId: user.uid, forceRefresh: true)) ?? optimistic
        } catch {
            schedulePendingEditRetry(uid: user.uid)
            throw mapError(error)
        }
    }

    public var hasPendingLocalEdit: Bool {
        guard let uid = authService.currentUser?.uid else { return false }
        return pendingLocalEdits[uid] != nil
    }

    public var currentUserPendingEdit: PendingProfileEdit? {
        guard let uid = authService.currentUser?.uid else { return nil }
        return pendingLocalEdits[uid]
    }

    public func resumePendingLocalEdit(for uid: String? = nil) {
        guard let key = uid ?? authService.currentUser?.uid else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.pendingLocalEdits[key] == nil,
               let stored = try? await self.localStore.loadPendingProfileEdit(for: key) {
                self.pendingLocalEdits[key] = stored
                self.applyLocalEdit(stored, uid: key)
            }
            guard self.pendingLocalEdits[key] != nil else { return }
            self.schedulePendingEditRetry(uid: key)
        }
    }

    @discardableResult
    private func applying(_ edit: PendingProfileEdit, to profile: SocialUserProfile) -> SocialUserProfile {
        var merged = profile
        if let displayName = edit.displayName { merged.displayName = displayName }
        if let bio = edit.bio { merged.bio = bio.isEmpty ? nil : bio }
        if let username = edit.username, !username.isEmpty { merged.username = username }
        if let favoriteGenres = edit.favoriteGenres { merged.favoriteGenres = favoriteGenres }
        if let avatarURL = edit.avatarURL { merged.avatarURL = avatarURL }
        merged.updatedAt = edit.lastAttemptAt ?? edit.createdAt
        return merged
    }

    @discardableResult
    private func applyLocalEdit(_ edit: PendingProfileEdit, uid: String) -> SocialUserProfile {
        let base = (currentProfile?.id == uid ? currentProfile : nil) ?? SocialUserProfile(
            id: uid,
            username: edit.username ?? "",
            displayName: edit.displayName ?? "",
            bio: edit.bio,
            avatarURL: edit.avatarURL,
            favoriteGenres: edit.favoriteGenres ?? [],
            isAnonymous: authService.currentUser?.isAnonymous ?? false
        )
        let merged = applying(edit, to: base)
        currentProfile = merged
        observedProfiles[uid] = merged
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.cacheManager.set(merged, forKey: self.cacheKey(for: uid), ownerUserId: uid)
            await self.persistProfileToLocalStore(merged, accountUid: uid)
        }
        return merged
    }

    private func persistPendingEdit(_ edit: PendingProfileEdit, uid: String) {
        var stored = edit
        stored.uid = uid
        if stored.lastAttemptAt == nil { stored.lastAttemptAt = Date() }
        pendingLocalEdits[uid] = stored
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.localStore.savePendingProfileEdit(stored, for: uid)
            try? await self.cacheManager.set(stored, forKey: self.pendingEditCacheKey(for: uid), ownerUserId: uid)
        }
    }

    private func clearPendingEdit(uid: String) {
        pendingLocalEdits.removeValue(forKey: uid)
        retryTasks[uid]?.cancel()
        retryTasks[uid] = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.localStore.clearPendingProfileEdit(for: uid)
            await self.cacheManager.remove(forKey: self.pendingEditCacheKey(for: uid))
        }
    }

    private func pendingEditCacheKey(for uid: String) -> String {
        "profile.pending.\(uid)"
    }

    private func writePendingEdit(_ edit: PendingProfileEdit, uid: String) async throws {
        let firestore = try bootstrap.firestore()
        if edit.isCreate, let profile = currentProfile, profile.id == uid {
            try await firestore.collection("users").document(uid).setData(Self.profileDocument(profile), merge: true)
            return
        }
        var fields: [String: Any] = ["updatedAt": FieldValue.serverTimestamp()]
        if let displayName = edit.displayName { fields["displayName"] = displayName }
        if let bio = edit.bio { fields["bio"] = bio }
        if let favoriteGenres = edit.favoriteGenres { fields["favoriteGenres"] = favoriteGenres }
        if let avatarURL = edit.avatarURL { fields["avatarURL"] = avatarURL.absoluteString }
        try await firestore.collection("users").document(uid).setData(fields, merge: true)
    }

    private func schedulePendingEditRetry(uid: String) {
        guard retryTasks[uid] == nil, pendingLocalEdits[uid] != nil else { return }
        retryTasks[uid] = Task { @MainActor [weak self] in
            guard let self else { return }
            for delay in Self.retryBackoff {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, var edit = self.pendingLocalEdits[uid] else { return }
                edit.attempts += 1
                edit.lastAttemptAt = Date()
                self.pendingLocalEdits[uid] = edit
                do {
                    if let username = edit.username, !username.isEmpty {
                        try await Self.runReserveUsernameTransaction(
                            firestore: try self.bootstrap.firestore(),
                            uid: uid,
                            normalized: username
                        )
                    }
                    try await self.writePendingEdit(edit, uid: uid)
                    await self.diagnostics.recordFirestoreWrite()
                    self.clearPendingEdit(uid: uid)
                    _ = try? await self.fetchProfile(userId: uid, forceRefresh: true)
                    return
                } catch {
                    try? await self.localStore.savePendingProfileEdit(edit, for: uid)
                }
            }
            self.retryTasks[uid] = nil
        }
    }

    nonisolated static func profileDocument(_ profile: SocialUserProfile) -> [String: Any] {
        var fields: [String: Any] = [
            "id": profile.id,
            "displayName": profile.displayName,
            "profileVisibility": profile.privacy.profileVisibility.rawValue,
            "listeningVisibility": profile.privacy.listeningActivityVisibility.rawValue,
            "messagingPreference": profile.privacy.allowDirectMessagesFrom.rawValue,
            "friendshipPreference": profile.privacy.allowFriendRequestsFrom.rawValue,
            "accountStatus": "active",
            "createdAt": Timestamp(date: profile.createdAt),
            "updatedAt": Timestamp(date: profile.updatedAt),
            "schemaVersion": profile.schemaVersion,
        ]
        if !profile.username.isEmpty {
            fields["username"] = profile.username
        }
        if let bio = profile.bio, !bio.isEmpty {
            fields["bio"] = bio
        }
        if let avatarURL = profile.avatarURL {
            fields["avatarURL"] = avatarURL.absoluteString
        }
        if !profile.favoriteGenres.isEmpty {
            fields["favoriteGenres"] = profile.favoriteGenres
        }
        return fields
    }

    @discardableResult
    public func reserveUsername(_ rawUsername: String) async throws -> String {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let normalized = try UsernameValidator.validate(rawUsername)
        let firestore = try bootstrap.firestore()
        let uid = user.uid

        do {
            try await Self.runReserveUsernameTransaction(
                firestore: firestore,
                uid: uid,
                normalized: normalized
            )
            await diagnostics.recordFirestoreWrite(count: 2)

            if var profile = currentProfile, profile.id == user.uid {
                profile.username = normalized
                profile.updatedAt = Date()
                currentProfile = profile
                observedProfiles[user.uid] = profile
                try? await cacheManager.set(profile, forKey: cacheKey(for: user.uid), ownerUserId: user.uid)
            }
            return normalized
        } catch {
            let nsError = error as NSError
            if nsError.domain == "OpenSocialKit.UsernameTaken" {
                throw SocialError.usernameTaken(normalized)
            }
            var edit = pendingLocalEdits[uid] ?? PendingProfileEdit(uid: uid)
            edit.username = normalized
            edit.lastAttemptAt = Date()
            persistPendingEdit(edit, uid: uid)
            schedulePendingEditRetry(uid: uid)
            throw mapError(error)
        }
    }

    nonisolated private static func runReserveUsernameTransaction(
        firestore: Firestore,
        uid: String,
        normalized: String
    ) async throws {
        let usernameRef = firestore.collection("usernames").document(normalized)
        let userRef = firestore.collection("users").document(uid)
        let usernamesCollection = firestore.collection("usernames")

        _ = try await firestore.runTransaction { transaction, errorPointer in
            do {
                let usernameSnap = try transaction.getDocument(usernameRef)
                if usernameSnap.exists,
                   let existingUid = usernameSnap.data()?["uid"] as? String,
                   existingUid != uid {
                    errorPointer?.pointee = NSError(
                        domain: "OpenSocialKit.UsernameTaken",
                        code: 409,
                        userInfo: [NSLocalizedDescriptionKey: normalized]
                    )
                    return nil
                }

                let userSnap = try transaction.getDocument(userRef)
                if let oldUsername = (userSnap.data()?["username"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased(),
                   !oldUsername.isEmpty,
                   oldUsername != normalized {
                    transaction.deleteDocument(usernamesCollection.document(oldUsername))
                }

                transaction.setData([
                    "uid": uid,
                    "username": normalized,
                    "createdAt": userSnap.data()?["createdAt"] ?? Timestamp(date: Date()),
                ], forDocument: usernameRef)

                if userSnap.exists {
                    transaction.setData([
                        "username": normalized,
                        "updatedAt": FieldValue.serverTimestamp(),
                    ], forDocument: userRef, merge: true)
                }
                return normalized
            } catch let error as NSError {
                errorPointer?.pointee = error
                return nil
            }
        }
    }

    @discardableResult
    public func uploadAvatar(imageData: Data) async throws -> URL {
        guard let imageFormat = detectImageFormat(imageData) else {
            if imageData.isEmpty {
                throw SocialError.invalidPayload("Avatar image data is empty.")
            }
            throw SocialError.invalidPayload("Unsupported image format. Only PNG, JPEG, HEIC, and WebP images are permitted.")
        }
        return try await uploadAvatar(data: imageData, contentType: imageFormat.mimeType)
    }

    @discardableResult
    public func uploadAvatar(data: Data, contentType: String) async throws -> URL {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard !data.isEmpty else {
            throw SocialError.invalidPayload("Avatar image data is empty.")
        }
        guard data.count <= Self.maxAvatarBytes else {
            throw SocialError.quotaExceeded("Avatar image exceeds the 120 KB limit.")
        }
        guard let detected = detectImageFormat(data) else {
            throw SocialError.invalidPayload("Unsupported image format. Only PNG, JPEG, HEIC, and WebP images are permitted.")
        }

        let resolvedMime = contentType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? detected.mimeType
            : contentType.trimmingCharacters(in: .whitespacesAndNewlines)
        let dataURLString = "data:\(resolvedMime);base64,\(data.base64EncodedString())"
        guard let dataURL = URL(string: dataURLString) else {
            throw SocialError.encodingError("Failed to construct avatar data URL.")
        }

        do {
            _ = try await updateProfile(UserProfileUpdate(avatarURL: dataURL))
            SocialLogger.firestore.info("Saved inline avatar for \(SocialLogger.redact(userId: user.uid), privacy: .public)")
            return dataURL
        } catch {
            throw mapError(error)
        }
    }

    public func shareProfileURL(for profile: SocialUserProfile) -> URL? {
        if !profile.username.isEmpty {
            return deepLinkParser.universalLink(for: .profile(identifier: profile.username, isUsername: true))
        }
        return deepLinkParser.universalLink(for: .profile(identifier: profile.id, isUsername: false))
    }

    public func exportPersonalDataJSON(privacyService: PrivacyService? = nil) async throws -> Data {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: true)

        let profile: SocialUserProfile?
        if let current = currentProfile, current.id == user.uid {
            profile = current
        } else {
            profile = try? await fetchProfile(userId: user.uid, forceRefresh: true)
        }

        let privateSettings: SocialPrivatePrivacySettings?
        if let privacyService {
            privateSettings = try? await privacyService.fetchSettings()
        } else {
            privateSettings = nil
        }

        let conversations = (try? await localStore.loadConversations(for: user.uid)) ?? []
        let pendingOutbox = (try? await localStore.loadPendingOutboxMessages(for: user.uid)) ?? []
        let preferences = (try? await localStore.loadPreferences(for: user.uid)) ?? SocialLocalPreferences()
        let pendingInvitations = (try? await localStore.loadPendingInvitations(for: user.uid)) ?? []

        let exportPayload = PersonalSocialDataExport(
            exportedAt: Date(),
            userId: user.uid,
            profile: profile,
            privacySettings: privateSettings,
            localPreferences: preferences,
            conversations: conversations,
            pendingOutboxMessages: pendingOutbox,
            pendingInvitations: pendingInvitations
        )

        let encoder = FirestoreCodableHelpers.makeJSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(exportPayload)
        } catch {
            throw SocialError.encodingError(error.localizedDescription)
        }
    }

    private struct UncheckedSendableBox<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) {
            self.value = value
        }
    }

    private struct PersonalSocialDataExport: Codable, Sendable {
        var exportedAt: Date
        var userId: String
        var profile: SocialUserProfile?
        var privacySettings: SocialPrivatePrivacySettings?
        var localPreferences: SocialLocalPreferences
        var conversations: [Conversation]
        var pendingOutboxMessages: [SocialMessage]
        var pendingInvitations: [SocialInvitation]
    }

    private struct DetectedImageFormat {
        let mimeType: String
        let fileExtension: String
    }

    private func detectImageFormat(_ data: Data) -> DetectedImageFormat? {
        guard data.count >= 12 else { return nil }
        let bytes = [UInt8](data.prefix(12))

        if bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47,
           bytes[4] == 0x0D, bytes[5] == 0x0A, bytes[6] == 0x1A, bytes[7] == 0x0A {
            return DetectedImageFormat(mimeType: "image/png", fileExtension: "png")
        }
        if bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return DetectedImageFormat(mimeType: "image/jpeg", fileExtension: "jpg")
        }
        if bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            return DetectedImageFormat(mimeType: "image/webp", fileExtension: "webp")
        }
        if bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
            let brand = String(bytes: bytes[8...11], encoding: .ascii) ?? ""
            if ["heic", "heix", "hevc", "mif1", "msf1"].contains(brand) {
                return DetectedImageFormat(mimeType: "image/heic", fileExtension: "heic")
            }
        }
        return nil
    }

    private func assertCanView(_ profile: SocialUserProfile, viewerId: String?, isFriend: Bool) throws {
        let isBlocked = (viewerId != profile.id) && (moderationService?.isBlocked(profile.id) ?? false)
        guard PrivacyService.canViewProfile(target: profile, viewerId: viewerId, isFriend: isFriend, isBlocked: isBlocked) else {
            if isBlocked {
                throw SocialError.blocked(userId: profile.id)
            }
            throw SocialError.permissionDenied("This profile is private.")
        }
    }

    private func persistProfileToLocalStore(_ profile: SocialUserProfile, accountUid: String) async {
        var existing = (try? await localStore.loadProfiles(for: accountUid)) ?? []
        existing.removeAll { $0.id == profile.id }
        existing.append(profile)
        try? await localStore.saveProfiles(existing, for: accountUid)
    }

    private func cacheKey(for uid: String) -> String {
        "profile.user.\(uid)"
    }

    private func mapError(_ error: Error) -> SocialError {
        if let social = error as? SocialError { return social }
        let nsError = error as NSError
        if nsError.domain == FirestoreErrorDomain,
           let code = FirestoreErrorCode.Code(rawValue: nsError.code) {
            switch code {
            case .permissionDenied:
                return .permissionDenied(nsError.localizedDescription)
            case .resourceExhausted:
                return .rateLimited(retryAfterSeconds: nil)
            case .invalidArgument:
                return .invalidPayload(nsError.localizedDescription)
            case .unavailable, .deadlineExceeded:
                return .networkUnavailable
            default:
                break
            }
        }
        return .backendError(code: String(nsError.code), message: SocialLogger.redact(text: nsError.localizedDescription))
    }
}
