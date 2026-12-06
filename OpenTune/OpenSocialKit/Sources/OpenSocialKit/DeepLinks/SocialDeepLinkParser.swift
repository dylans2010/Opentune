import Foundation

/// Typed deep link destinations across the OpenSocialKit ecosystem.
public enum SocialDeepLink: Sendable, Hashable {
    case profile(identifier: String, isUsername: Bool = false)
    case sharedPlaylist(playlistId: String, shareToken: String? = nil)
    case collaborativePlaylist(playlistId: String)
    case sharedSession(sessionId: String, joinCode: String? = nil)
    case invitation(token: String)
    case musicRoom(roomId: String)
    case blend(blendId: String)
    case groupDiscovery(sessionId: String)
    case conversation(conversationId: String, messageId: String? = nil)
    case friendRequests
    case notifications
}

/// Parses and builds Universal Links (`https://<domain>/social/...`) and custom scheme URLs
/// (`opentune://social/...`) for all OpenSocialKit destinations.
public struct SocialDeepLinkParser: Sendable, Equatable {
    public static let defaultUniversalLinkHost = "opentune.app"
    public static let defaultCustomScheme = "opentune"

    public let universalLinkHost: String
    public let customScheme: String

    public init(
        universalLinkHost: String = SocialDeepLinkParser.defaultUniversalLinkHost,
        customScheme: String = SocialDeepLinkParser.defaultCustomScheme
    ) {
        self.universalLinkHost = universalLinkHost.lowercased()
        self.customScheme = customScheme.lowercased()
    }

    // MARK: - URL Building

    /// Builds a Universal Link URL (`https://<universalLinkHost>/social/...`) for `destination`.
    public func universalLink(for destination: SocialDeepLink) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = universalLinkHost
        let (pathSegments, queryItems) = routeComponents(for: destination)
        components.path = "/" + (["social"] + pathSegments).joined(separator: "/")
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }

    /// Builds a custom scheme URL (`<customScheme>://social/...`) for `destination`.
    public func customSchemeURL(for destination: SocialDeepLink) -> URL? {
        var components = URLComponents()
        components.scheme = customScheme
        components.host = "social"
        let (pathSegments, queryItems) = routeComponents(for: destination)
        components.path = "/" + pathSegments.joined(separator: "/")
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }

    // MARK: - URL Parsing

    /// Parses either a Universal Link or custom scheme URL into a `SocialDeepLink`.
    /// Returns `nil` if the URL does not belong to OpenSocialKit or is malformed.
    public func parse(_ url: URL) -> SocialDeepLink? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let segments: [String]
        let scheme = components.scheme?.lowercased() ?? ""
        let host = components.host?.lowercased() ?? ""
        let rawPathSegments = components.path
            .split(separator: "/")
            .map { String($0) }
            .filter { !$0.isEmpty }

        if scheme == customScheme {
            if host == "social" {
                segments = rawPathSegments
            } else if !host.isEmpty {
                // Support shorthand custom scheme links like opentune://profile/<id>
                segments = [host] + rawPathSegments
            } else {
                return nil
            }
        } else if scheme == "https" || scheme == "http" {
            let normalizedHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            guard normalizedHost == universalLinkHost else { return nil }
            guard rawPathSegments.first?.lowercased() == "social" else { return nil }
            segments = Array(rawPathSegments.dropFirst())
        } else {
            return nil
        }

        guard let route = segments.first?.lowercased() else { return nil }
        let query = Dictionary(
            (components.queryItems ?? []).compactMap { item -> (String, String)? in
                guard let value = item.value, !value.isEmpty else { return nil }
                return (item.name.lowercased(), value)
            },
            uniquingKeysWith: { first, _ in first }
        )

        switch route {
        case "u", "user", "profile":
            guard segments.count >= 2, !segments[1].isEmpty else { return nil }
            let rawIdentifier = segments[1]
            if rawIdentifier.hasPrefix("@") {
                return .profile(identifier: String(rawIdentifier.dropFirst()), isUsername: true)
            }
            let isUsername = route == "u" || query["by"]?.lowercased() == "username"
            return .profile(identifier: rawIdentifier, isUsername: isUsername)

        case "playlist", "playlists":
            guard segments.count >= 2, !segments[1].isEmpty else { return nil }
            if segments[1].lowercased() == "collab", segments.count >= 3, !segments[2].isEmpty {
                return .collaborativePlaylist(playlistId: segments[2])
            }
            let token = query["token"] ?? query["t"]
            return .sharedPlaylist(playlistId: segments[1], shareToken: token)

        case "collab", "collaborative":
            guard segments.count >= 2, !segments[1].isEmpty else { return nil }
            return .collaborativePlaylist(playlistId: segments[1])

        case "session", "sessions", "listen":
            guard segments.count >= 2, !segments[1].isEmpty else { return nil }
            let code = query["code"] ?? query["join"]
            return .sharedSession(sessionId: segments[1], joinCode: code)

        case "invite", "invites", "invitation":
            if segments.count >= 2, !segments[1].isEmpty {
                return .invitation(token: segments[1])
            }
            if let token = query["token"] ?? query["t"], !token.isEmpty {
                return .invitation(token: token)
            }
            return nil

        case "room", "rooms":
            guard segments.count >= 2, !segments[1].isEmpty else { return nil }
            return .musicRoom(roomId: segments[1])

        case "blend", "blends":
            guard segments.count >= 2, !segments[1].isEmpty else { return nil }
            return .blend(blendId: segments[1])

        case "discovery", "discover":
            guard segments.count >= 2, !segments[1].isEmpty else { return nil }
            return .groupDiscovery(sessionId: segments[1])

        case "chat", "message", "messages", "conversation", "conversations":
            guard segments.count >= 2, !segments[1].isEmpty else { return nil }
            let messageId = query["message"] ?? query["messageid"] ?? query["m"]
            return .conversation(conversationId: segments[1], messageId: messageId)

        case "friends", "friend-requests":
            return .friendRequests

        case "notifications":
            return .notifications

        default:
            return nil
        }
    }

    // MARK: - Private

    private func routeComponents(for destination: SocialDeepLink) -> ([String], [URLQueryItem]) {
        switch destination {
        case .profile(let identifier, let isUsername):
            if isUsername {
                let normalized = UsernameValidator.normalize(identifier)
                return (["u", normalized], [])
            }
            return (["profile", identifier], [])

        case .sharedPlaylist(let playlistId, let shareToken):
            var items: [URLQueryItem] = []
            if let shareToken, !shareToken.isEmpty {
                items.append(URLQueryItem(name: "token", value: shareToken))
            }
            return (["playlist", playlistId], items)

        case .collaborativePlaylist(let playlistId):
            return (["collab", playlistId], [])

        case .sharedSession(let sessionId, let joinCode):
            var items: [URLQueryItem] = []
            if let joinCode, !joinCode.isEmpty {
                items.append(URLQueryItem(name: "code", value: joinCode))
            }
            return (["session", sessionId], items)

        case .invitation(let token):
            return (["invite", token], [])

        case .musicRoom(let roomId):
            return (["room", roomId], [])

        case .blend(let blendId):
            return (["blend", blendId], [])

        case .groupDiscovery(let sessionId):
            return (["discovery", sessionId], [])

        case .conversation(let conversationId, let messageId):
            var items: [URLQueryItem] = []
            if let messageId, !messageId.isEmpty {
                items.append(URLQueryItem(name: "message", value: messageId))
            }
            return (["conversation", conversationId], items)

        case .friendRequests:
            return (["friends"], [])

        case .notifications:
            return (["notifications"], [])
        }
    }
}
