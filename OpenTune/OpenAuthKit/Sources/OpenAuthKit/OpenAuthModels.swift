import Foundation

public struct OpenAuthUser: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let email: String?
    public let name: String?
    public let nickname: String?
    public let pictureURL: URL?
    public let emailVerified: Bool

    public init(
        id: String,
        email: String? = nil,
        name: String? = nil,
        nickname: String? = nil,
        pictureURL: URL? = nil,
        emailVerified: Bool = false
    ) {
        self.id = id
        self.email = email
        self.name = name
        self.nickname = nickname
        self.pictureURL = pictureURL
        self.emailVerified = emailVerified
    }

    public var displayName: String {
        if let name = Self.trimmedNonEmpty(name) {
            return name
        }
        if let nickname = Self.trimmedNonEmpty(nickname) {
            return nickname
        }
        if let email = Self.trimmedNonEmpty(email) {
            if let atIndex = email.firstIndex(of: "@") {
                let prefix = String(email[..<atIndex])
                if !prefix.isEmpty {
                    return prefix
                }
            }
            return email
        }
        return "Listenify Listener"
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

public enum OpenAuthState: Sendable, Equatable {
    case signedOut
    case signingIn
    case signedIn(OpenAuthUser)
}

public enum OpenAuthError: LocalizedError, Sendable, Equatable {
    case missingConfiguration
    case cancelled
    case authenticationFailed(String)
    case tokenExchangeFailed(String)
    case notSignedIn

    public var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            return "Auth0 is not configured yet. Add a valid Auth0.plist with Domain and ClientId to your app bundle."
        case .cancelled:
            return "Sign in was cancelled."
        case .authenticationFailed(let message):
            return message.isEmpty ? "Authentication failed. Please try again." : message
        case .tokenExchangeFailed(let message):
            return message.isEmpty
                ? "Could not finish linking your Listenify session. Please try again."
                : message
        case .notSignedIn:
            return "You are not signed in to an Listenify account."
        }
    }
}
