import Foundation
import OpenTuneCore

struct SearchProviderCapabilities: OptionSet, Hashable, Sendable {
    let rawValue: Int

    static let songs = SearchProviderCapabilities(rawValue: 1 << 0)
    static let artists = SearchProviderCapabilities(rawValue: 1 << 1)
    static let albums = SearchProviderCapabilities(rawValue: 1 << 2)
    static let playlists = SearchProviderCapabilities(rawValue: 1 << 3)
    static let radio = SearchProviderCapabilities(rawValue: 1 << 4)
    static let lyrics = SearchProviderCapabilities(rawValue: 1 << 5)
    static let suggestions = SearchProviderCapabilities(rawValue: 1 << 6)
    static let pagination = SearchProviderCapabilities(rawValue: 1 << 7)
    static let offline = SearchProviderCapabilities(rawValue: 1 << 8)
    static let metadata = SearchProviderCapabilities(rawValue: 1 << 9)

    static let music: SearchProviderCapabilities = [.songs, .artists, .albums, .playlists]

    static func capability(for kind: SearchEntityKind) -> SearchProviderCapabilities {
        switch kind {
        case .song: return .songs
        case .artist: return .artists
        case .album: return .albums
        case .playlist: return .playlists
        case .radioStation: return .radio
        case .musicMetadata: return .metadata
        }
    }
}

struct SearchProviderRequest: Sendable {
    var query: SearchAnalyzedQuery
    var intent: SearchIntent
    var category: SearchCategory
    var remoteText: String
    var limit: Int
}

extension SearchProviderRequest {
    static let lyricsContentTokenThreshold = 3

    var trimmedRemoteText: String {
        remoteText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var wantsRadio: Bool {
        category == .radio || intent.kind == .radio
    }

    var wantsLyrics: Bool {
        if category == .lyrics || intent.kind == .lyrics { return true }
        return category == .all && query.contentTokens.count >= Self.lyricsContentTokenThreshold
    }

    var isLocalOnly: Bool {
        intent.isLocalOnly || intent.scope != .everything || query.scopeHint != .everything
            || intent.kind == .library || intent.kind == .downloads
    }

    var requiredCapabilities: SearchProviderCapabilities {
        switch category {
        case .lyrics:
            return .lyrics
        case .songs, .artists, .albums, .playlists, .radio:
            return category.entityKind.map(SearchProviderCapabilities.capability(for:)) ?? .music
        case .all:
            var required = SearchProviderCapabilities.music.union(.metadata)
            if wantsRadio { required.insert(.radio) }
            if wantsLyrics { required.insert(.lyrics) }
            return required
        }
    }
}

struct SearchProviderPage: Sendable {
    var candidates: [SearchCandidate]
    var continuation: String?

    static let empty = SearchProviderPage(candidates: [], continuation: nil)
}

protocol SearchProvider: Sendable {
    var id: SearchSourceID { get }
    var capabilities: SearchProviderCapabilities { get }
    var requiresNetwork: Bool { get }
    func search(_ request: SearchProviderRequest) async throws -> SearchProviderPage
    func loadMore(_ continuation: String, request: SearchProviderRequest) async throws -> SearchProviderPage
    func suggestions(for input: String) async throws -> [String]
}

extension SearchProvider {
    func loadMore(_ continuation: String, request: SearchProviderRequest) async throws -> SearchProviderPage {
        throw StructuredNetworkError.notFound
    }

    func suggestions(for input: String) async throws -> [String] {
        []
    }
}

enum SearchProviderEvent: Sendable {
    case page(SearchSourceID, SearchProviderPage)
    case failed(SearchSourceID, StructuredNetworkError)
    case finished(SearchSourceID)
}

extension StructuredNetworkError {
    var searchFailureReason: String {
        switch self {
        case .offline: return "offline"
        case .timeout: return "timeout"
        case .rateLimited: return "rateLimited"
        case .unauthorized: return "unauthorized"
        case .notFound: return "notFound"
        case .serverError: return "serverError"
        case .decodingFailed: return "decodingFailed"
        case .unplayable: return "unplayable"
        case .noStream: return "noStream"
        case .cancelled: return "cancelled"
        case .unknown: return "unknown"
        }
    }

    var isTransientSearchFailure: Bool {
        switch self {
        case .timeout, .serverError: return true
        default: return false
        }
    }

    var isSearchCancellation: Bool {
        if case .cancelled = self { return true }
        return false
    }
}
