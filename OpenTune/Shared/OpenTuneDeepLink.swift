import Foundation

enum OpenTuneDeepLink: Equatable, Sendable {
    enum TransferDestination: String, Equatable, Sendable {
        case hub, center, unmatched
    }

    case nowPlaying
    case lyrics
    case playlist(id: String)
    case mix(id: String)
    case play(videoId: String, title: String?, artist: String?)
    case search(query: String?)
    case library
    case statistics
    case dj
    case downloads
    case queue
    case liked
    case recents
    case transfer(TransferDestination)

    static let scheme = "opentune"

    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .nowPlaying:
            components.host = "nowplaying"
        case .lyrics:
            components.host = "lyrics"
        case .library:
            components.host = "library"
        case .playlist(let id):
            components.host = "playlist"
            components.path = "/" + id
        case .mix(let id):
            components.host = "mix"
            components.path = "/" + id
        case .play(let videoId, let title, let artist):
            components.host = "play"
            components.path = "/" + videoId
            var items: [URLQueryItem] = []
            if let title { items.append(URLQueryItem(name: "title", value: title)) }
            if let artist { items.append(URLQueryItem(name: "artist", value: artist)) }
            components.queryItems = items.isEmpty ? nil : items
        case .search(let query):
            components.host = "search"
            if let query, !query.isEmpty { components.queryItems = [URLQueryItem(name: "q", value: query)] }
        case .statistics:
            components.host = "statistics"
        case .dj:
            components.host = "dj"
        case .downloads:
            components.host = "downloads"
        case .queue:
            components.host = "queue"
        case .liked:
            components.host = "liked"
        case .recents:
            components.host = "recents"
        case .transfer(let destination):
            components.host = "transfer"
            if destination != .hub { components.path = "/" + destination.rawValue }
        }
        return components.url ?? URL(string: "opentune://nowplaying")!
    }

    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let host = (components.host ?? "").lowercased()
        let pathParts = components.path.split(separator: "/").map(String.init)
        let firstPath = pathParts.first?.removingPercentEncoding ?? pathParts.first
        func query(_ name: String) -> String? {
            components.queryItems?.first(where: { $0.name == name })?.value
        }
        switch host {
        case "nowplaying", "now-playing":
            self = .nowPlaying
        case "lyrics":
            self = .lyrics
        case "library":
            self = .library
        case "playlist":
            guard let id = firstPath, !id.isEmpty else { return nil }
            self = .playlist(id: id)
        case "mix":
            guard let id = firstPath, !id.isEmpty else { return nil }
            self = .mix(id: id)
        case "play":
            guard let id = firstPath, !id.isEmpty else { return nil }
            self = .play(videoId: id, title: query("title"), artist: query("artist"))
        case "search":
            self = .search(query: query("q"))
        case "statistics", "stats", "rewind":
            self = .statistics
        case "dj":
            self = .dj
        case "downloads":
            self = .downloads
        case "queue":
            self = .queue
        case "liked", "favorites":
            self = .liked
        case "recents", "recently-played":
            self = .recents
        case "transfer":
            guard let part = firstPath?.lowercased(), !part.isEmpty else {
                self = .transfer(.hub)
                return
            }
            guard let destination = TransferDestination(rawValue: part) else { return nil }
            self = .transfer(destination)
        default:
            return nil
        }
    }
}
