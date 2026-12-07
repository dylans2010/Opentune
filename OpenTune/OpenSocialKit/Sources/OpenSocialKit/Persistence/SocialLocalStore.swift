import Foundation

/// User-level social preferences persisted locally per account.
public struct SocialLocalPreferences: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var enablePresenceBroadcast: Bool
    public var enableListeningStatusBroadcast: Bool
    public var enablePushNotifications: Bool
    public var musicDropDiscoverability: MusicDropDiscoverability
    public var autoSyncCollaborativePlaylists: Bool
    public var schemaVersion: Int

    public init(
        enablePresenceBroadcast: Bool = true,
        enableListeningStatusBroadcast: Bool = true,
        enablePushNotifications: Bool = true,
        musicDropDiscoverability: MusicDropDiscoverability = .friendsOnly,
        autoSyncCollaborativePlaylists: Bool = true,
        schemaVersion: Int = Self.currentSchemaVersion
    ) {
        self.enablePresenceBroadcast = enablePresenceBroadcast
        self.enableListeningStatusBroadcast = enableListeningStatusBroadcast
        self.enablePushNotifications = enablePushNotifications
        self.musicDropDiscoverability = musicDropDiscoverability
        self.autoSyncCollaborativePlaylists = autoSyncCollaborativePlaylists
        self.schemaVersion = schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enablePresenceBroadcast = try c.decodeIfPresent(Bool.self, forKey: .enablePresenceBroadcast) ?? true
        self.enableListeningStatusBroadcast = try c.decodeIfPresent(Bool.self, forKey: .enableListeningStatusBroadcast) ?? true
        self.enablePushNotifications = try c.decodeIfPresent(Bool.self, forKey: .enablePushNotifications) ?? true
        self.musicDropDiscoverability = try c.decodeIfPresent(MusicDropDiscoverability.self, forKey: .musicDropDiscoverability) ?? .friendsOnly
        self.autoSyncCollaborativePlaylists = try c.decodeIfPresent(Bool.self, forKey: .autoSyncCollaborativePlaylists) ?? true
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
    }
}

/// Envelope adding schema version and optional expiration to persisted payloads.
private struct VersionedEnvelope<Payload: Codable>: Codable {
    var schemaVersion: Int
    var savedAt: Date
    var expiresAt: Date?
    var payload: Payload
}

/// Account-isolated authoritative local persistence under
/// `Application Support/OpenTune/Social/<uid>/`.
public actor SocialLocalStore {
    public static let currentSchemaVersion = 1

    private let baseDirectory: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(baseDirectory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.baseDirectory = appSupport
                .appendingPathComponent("OpenTune", isDirectory: true)
                .appendingPathComponent("Social", isDirectory: true)
        }
        self.encoder = FirestoreCodableHelpers.makeJSONEncoder()
        self.decoder = FirestoreCodableHelpers.makeJSONDecoder()
    }

    // MARK: - Account Directory Management

    public func accountDirectory(for uid: String) throws -> URL {
        let sanitized = sanitizePathSegment(uid)
        let dir = baseDirectory.appendingPathComponent(sanitized, isDirectory: true)
        if !fileManager.fileExists(atPath: dir.path) {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// Removes all persisted data for a specific account (called on logout/account deletion).
    public func clearAccount(uid: String) throws {
        let sanitized = sanitizePathSegment(uid)
        let dir = baseDirectory.appendingPathComponent(sanitized, isDirectory: true)
        if fileManager.fileExists(atPath: dir.path) {
            try fileManager.removeItem(at: dir)
        }
    }

    /// Removes all persisted social accounts from disk.
    public func clearAllAccounts() throws {
        if fileManager.fileExists(atPath: baseDirectory.path) {
            try fileManager.removeItem(at: baseDirectory)
        }
    }

    // MARK: - Profiles

    public func saveProfiles(_ profiles: [SocialUserProfile], for uid: String, ttl: TimeInterval? = 7 * 86_400) throws {
        try write(profiles, to: "profiles.json", uid: uid, ttl: ttl)
    }

    public func loadProfiles(for uid: String) throws -> [SocialUserProfile] {
        try read([SocialUserProfile].self, from: "profiles.json", uid: uid) ?? []
    }

    // MARK: - Conversations & Messages

    public func saveConversations(_ conversations: [Conversation], for uid: String) throws {
        try write(conversations, to: "conversations.json", uid: uid, ttl: nil)
    }

    public func loadConversations(for uid: String) throws -> [Conversation] {
        try read([Conversation].self, from: "conversations.json", uid: uid) ?? []
    }

    public func saveMessages(_ messages: [SocialMessage], conversationId: String, for uid: String) throws {
        let fileName = "messages_\(sanitizePathSegment(conversationId)).json"
        try write(messages, to: fileName, uid: uid, ttl: nil)
    }

    public func loadMessages(conversationId: String, for uid: String) throws -> [SocialMessage] {
        let fileName = "messages_\(sanitizePathSegment(conversationId)).json"
        return try read([SocialMessage].self, from: fileName, uid: uid) ?? []
    }

    // MARK: - Pending Outgoing Message Outbox

    public func savePendingOutboxMessages(_ messages: [SocialMessage], for uid: String) throws {
        try write(messages, to: "outbox_messages.json", uid: uid, ttl: nil)
    }

    public func loadPendingOutboxMessages(for uid: String) throws -> [SocialMessage] {
        try read([SocialMessage].self, from: "outbox_messages.json", uid: uid) ?? []
    }

    public func enqueueOutboxMessage(_ message: SocialMessage, for uid: String) throws {
        var existing = try loadPendingOutboxMessages(for: uid)
        existing.removeAll { $0.id == message.id }
        existing.append(message)
        try savePendingOutboxMessages(existing, for: uid)
    }

    public func removeOutboxMessage(id: String, for uid: String) throws {
        var existing = try loadPendingOutboxMessages(for: uid)
        existing.removeAll { $0.id == id }
        try savePendingOutboxMessages(existing, for: uid)
    }

    // MARK: - Pending Collaborative Playlist Operations

    public func savePendingPlaylistOperations(_ operations: [PendingPlaylistOperation], for uid: String) throws {
        try write(operations, to: "pending_playlist_ops.json", uid: uid, ttl: nil)
    }

    public func loadPendingPlaylistOperations(for uid: String) throws -> [PendingPlaylistOperation] {
        try read([PendingPlaylistOperation].self, from: "pending_playlist_ops.json", uid: uid) ?? []
    }

    public func enqueuePlaylistOperation(_ operation: PendingPlaylistOperation, for uid: String) throws {
        var existing = try loadPendingPlaylistOperations(for: uid)
        existing.removeAll { $0.id == operation.id }
        existing.append(operation)
        try savePendingPlaylistOperations(existing, for: uid)
    }

    public func removePlaylistOperation(id: String, for uid: String) throws {
        var existing = try loadPendingPlaylistOperations(for: uid)
        existing.removeAll { $0.id == id }
        try savePendingPlaylistOperations(existing, for: uid)
    }

    // MARK: - Preferences

    public func savePreferences(_ preferences: SocialLocalPreferences, for uid: String) throws {
        try write(preferences, to: "preferences.json", uid: uid, ttl: nil)
    }

    public func loadPreferences(for uid: String) throws -> SocialLocalPreferences {
        try read(SocialLocalPreferences.self, from: "preferences.json", uid: uid) ?? SocialLocalPreferences()
    }

    // MARK: - Recent Sessions

    public func saveRecentSessions(_ sessions: [SharedPlaylistSession], for uid: String, ttl: TimeInterval? = 14 * 86_400) throws {
        try write(sessions, to: "recent_sessions.json", uid: uid, ttl: ttl)
    }

    public func loadRecentSessions(for uid: String) throws -> [SharedPlaylistSession] {
        try read([SharedPlaylistSession].self, from: "recent_sessions.json", uid: uid) ?? []
    }

    // MARK: - Pending Invitations

    public func savePendingInvitations(_ invitations: [SocialInvitation], for uid: String) throws {
        try write(invitations, to: "pending_invitations.json", uid: uid, ttl: nil)
    }

    public func loadPendingInvitations(for uid: String) throws -> [SocialInvitation] {
        try read([SocialInvitation].self, from: "pending_invitations.json", uid: uid) ?? []
    }

    // MARK: - Pending Profile Edits

    /// A profile edit the backend has not accepted yet. It is stored without a
    /// TTL: losing it would make the user's change disappear from the profile.
    public func savePendingProfileEdit(_ edit: PendingProfileEdit, for uid: String) throws {
        try write(edit, to: "pending_profile_edit.json", uid: uid, ttl: nil)
    }

    public func loadPendingProfileEdit(for uid: String) throws -> PendingProfileEdit? {
        try read(PendingProfileEdit.self, from: "pending_profile_edit.json", uid: uid)
    }

    public func clearPendingProfileEdit(for uid: String) throws {
        let dir = try accountDirectory(for: uid)
        let url = dir.appendingPathComponent("pending_profile_edit.json", isDirectory: false)
        guard fileManager.fileExists(atPath: url.path) else { return }
        do {
            try fileManager.removeItem(at: url)
        } catch {
            throw SocialError.storageError("Failed removing pending profile edit: \(error.localizedDescription)")
        }
    }

    // MARK: - Generic File I/O

    private func write<T: Codable>(_ value: T, to fileName: String, uid: String, ttl: TimeInterval?) throws {
        let dir = try accountDirectory(for: uid)
        let url = dir.appendingPathComponent(fileName, isDirectory: false)
        let now = Date()
        let envelope = VersionedEnvelope(
            schemaVersion: Self.currentSchemaVersion,
            savedAt: now,
            expiresAt: ttl.map { now.addingTimeInterval($0) },
            payload: value
        )
        do {
            let data = try encoder.encode(envelope)
            try data.write(to: url, options: [.atomic])
        } catch {
            throw SocialError.storageError("Failed writing \(fileName): \(error.localizedDescription)")
        }
    }

    private func read<T: Codable>(_ type: T.Type, from fileName: String, uid: String) throws -> T? {
        let dir = try accountDirectory(for: uid)
        let url = dir.appendingPathComponent(fileName, isDirectory: false)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            let envelope = try decoder.decode(VersionedEnvelope<T>.self, from: data)
            if let expiresAt = envelope.expiresAt, expiresAt < Date() {
                try? fileManager.removeItem(at: url)
                return nil
            }
            return envelope.payload
        } catch {
            SocialLogger.storage.warning("Corrupted local store file \(fileName, privacy: .public); resetting.")
            try? fileManager.removeItem(at: url)
            return nil
        }
    }

    private func sanitizePathSegment(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let mapped = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let joined = String(mapped)
        return joined.isEmpty ? "default" : joined
    }
}
