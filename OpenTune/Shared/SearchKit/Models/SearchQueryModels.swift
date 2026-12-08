import Foundation

enum SearchCategory: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case all
    case songs
    case artists
    case albums
    case playlists
    case radio
    case lyrics

    var id: String { rawValue }

    var entityKind: SearchEntityKind? {
        switch self {
        case .all, .lyrics: return nil
        case .songs: return .song
        case .artists: return .artist
        case .albums: return .album
        case .playlists: return .playlist
        case .radio: return .radioStation
        }
    }
}

enum SearchScopeHint: String, Codable, Hashable, Sendable {
    case everything
    case library
    case downloads
    case liked
    case recentlyPlayed
}

struct SearchAnalyzedQuery: Hashable, Sendable {
    var raw: String
    var trimmed: String
    var exactKey: String
    var normalized: String
    var compact: String
    var tokens: [String]
    var quotedPhrases: [String]
    var contentTokens: [String]
    var contentText: String
    var typeHint: SearchEntityKind?
    var yearRange: ClosedRange<Int>?
    var genres: [String]
    var moods: [String]
    var featuredArtists: [String]
    var scopeHint: SearchScopeHint
    var wantsLyrics: Bool
    var similarToText: String?
    var isNaturalLanguage: Bool
    var languageCode: String?
    var latinized: String?

    var isEmpty: Bool { normalized.isEmpty && exactKey.isEmpty }
    var hasQuotedPhrase: Bool { !quotedPhrases.isEmpty }
    var hasDescriptiveFilters: Bool { yearRange != nil || !genres.isEmpty || !moods.isEmpty }
}

enum SearchIntentKind: String, Codable, Hashable, Sendable {
    case general
    case artist
    case song
    case album
    case playlist
    case radio
    case lyrics
    case genre
    case mood
    case releasePeriod
    case library
    case downloads
    case naturalLanguage
    case combined
}

struct SearchIntent: Hashable, Sendable {
    var kind: SearchIntentKind
    var targetKind: SearchEntityKind?
    var listKind: SearchEntityKind?
    var artistText: String?
    var titleText: String?
    var scope: SearchScopeHint
    var confidence: Double
    var isLocalOnly: Bool
    var usesSemanticSearch: Bool

    static let general = SearchIntent(
        kind: .general, targetKind: nil, listKind: nil, artistText: nil, titleText: nil,
        scope: .everything, confidence: 0, isLocalOnly: false, usesSemanticSearch: false
    )
}

struct SearchIntentEvidence: Hashable, Sendable {
    var exactNameKinds: Set<SearchEntityKind> = []
    var knownArtistNames: [String] = []

    static let none = SearchIntentEvidence()
}

struct SearchSuggestion: Hashable, Identifiable, Sendable {
    enum Origin: String, Hashable, Sendable {
        case history
        case library
        case index
        case provider
    }

    var text: String
    var origin: Origin
    var entity: SearchEntity?

    var id: String { "\(origin.rawValue):\(entity?.id ?? SearchText.normalizedKey(text))" }
}
