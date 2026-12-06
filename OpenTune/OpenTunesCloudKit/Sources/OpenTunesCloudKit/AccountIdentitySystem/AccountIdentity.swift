import Foundation

/// The full identity of one authenticated OpenTunes account on this device.
///
/// `email` is contact information, never the account key and never an
/// authorization mechanism.
public struct AccountIdentity: Codable, Hashable, Sendable {
    public var openTunesUserID: OpenTunesUserID
    public var auth0SubjectID: Auth0SubjectID
    public var firebaseUID: FirebaseUID
    public var email: String?
    public var emailVerified: Bool
    public var displayName: String?
    public var createdAt: Date

    public init(
        openTunesUserID: OpenTunesUserID,
        auth0SubjectID: Auth0SubjectID,
        firebaseUID: FirebaseUID,
        email: String? = nil,
        emailVerified: Bool = false,
        displayName: String? = nil,
        createdAt: Date = Date()
    ) {
        self.openTunesUserID = openTunesUserID
        self.auth0SubjectID = auth0SubjectID
        self.firebaseUID = firebaseUID
        self.email = Self.normalizedEmail(email)
        self.emailVerified = emailVerified
        self.displayName = displayName
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case openTunesUserID, auth0SubjectID, firebaseUID, email, emailVerified, displayName, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        openTunesUserID = try c.decode(OpenTunesUserID.self, forKey: .openTunesUserID)
        auth0SubjectID = try c.decode(Auth0SubjectID.self, forKey: .auth0SubjectID)
        firebaseUID = try c.decode(FirebaseUID.self, forKey: .firebaseUID)
        email = Self.normalizedEmail(try c.decodeIfPresent(String.self, forKey: .email))
        emailVerified = try c.decodeIfPresent(Bool.self, forKey: .emailVerified) ?? false
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    /// Lower-cased, trimmed contact address. Kept for display and support,
    /// never used to resolve an account.
    public static func normalizedEmail(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty, trimmed.contains("@"), trimmed.count <= 320 else {
            return nil
        }
        return trimmed
    }
}

/// A linked authentication provider. Linking is an explicit, verified action;
/// matching email addresses alone never link two identities.
public struct LinkedIdentity: Codable, Hashable, Sendable, Identifiable {
    public enum Provider: String, Codable, Sendable, CaseIterable {
        case auth0 = "auth0"
    }

    public var id: String { subject }
    public var provider: Provider
    public var subject: String
    public var emailAtLink: String?
    public var linkedAt: Date

    public init(provider: Provider, subject: String, emailAtLink: String? = nil, linkedAt: Date = Date()) {
        self.provider = provider
        self.subject = subject
        self.emailAtLink = AccountIdentity.normalizedEmail(emailAtLink)
        self.linkedAt = linkedAt
    }
}
