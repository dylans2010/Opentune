import Foundation

/// A profile edit the user made that the backend has not accepted yet.
///
/// While an edit is pending its fields win over the server document: the value
/// the user typed is persisted locally and stays on screen, and the edit is
/// replayed until Firestore accepts it. It is additive (every field optional) so
/// an older stored edit keeps decoding.
public struct PendingProfileEdit: Codable, Sendable, Hashable {
    public var uid: String
    public var displayName: String?
    public var bio: String?
    public var username: String?
    public var favoriteGenres: [String]?
    public var avatarURL: URL?
    /// The edit also has to create `users/{uid}` (the profile did not exist yet).
    public var isCreate: Bool
    public var attempts: Int
    public var lastAttemptAt: Date?
    public var createdAt: Date

    public init(
        uid: String,
        displayName: String? = nil,
        bio: String? = nil,
        username: String? = nil,
        favoriteGenres: [String]? = nil,
        avatarURL: URL? = nil,
        isCreate: Bool = false,
        attempts: Int = 0,
        lastAttemptAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.uid = uid
        self.displayName = displayName
        self.bio = bio
        self.username = username
        self.favoriteGenres = favoriteGenres
        self.avatarURL = avatarURL
        self.isCreate = isCreate
        self.attempts = attempts
        self.lastAttemptAt = lastAttemptAt
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case uid, displayName, bio, username, favoriteGenres, avatarURL
        case isCreate, attempts, lastAttemptAt, createdAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        uid = try container.decode(String.self, forKey: .uid)
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        bio = try container.decodeIfPresent(String.self, forKey: .bio)
        username = try container.decodeIfPresent(String.self, forKey: .username)
        favoriteGenres = try container.decodeIfPresent([String].self, forKey: .favoriteGenres)
        avatarURL = try container.decodeIfPresent(URL.self, forKey: .avatarURL)
        isCreate = try container.decodeIfPresent(Bool.self, forKey: .isCreate) ?? false
        attempts = try container.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        lastAttemptAt = try container.decodeIfPresent(Date.self, forKey: .lastAttemptAt)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}
