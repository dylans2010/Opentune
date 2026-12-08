import Foundation
import OpenTuneCore

struct SearchExactMatch: Hashable, Sendable {
    var tier: SearchRelevanceTier
    var relevance: Double
    var isIdentityVerified: Bool
}

enum SearchNameMatchLevel: Int, Hashable, Sendable {
    case exact
    case normalized
    case baseTitle
    case compact
    case article
    case latinized

    var quality: Double {
        switch self {
        case .exact: return 1
        case .normalized: return 0.96
        case .baseTitle: return 0.92
        case .compact: return 0.9
        case .article: return 0.88
        case .latinized: return 0.85
        }
    }
}

struct SearchRawExactMatch: Hashable, Sendable {
    var name: SearchNameMatchLevel?
    var titleAndArtist: Double?
}

enum SearchScript {
    static func isLatin(_ text: String) -> Bool {
        !text.unicodeScalars.contains { $0.value > 0x024F && $0.properties.isAlphabetic }
    }

    static func strippingArticle(_ normalized: String) -> String {
        normalized.hasPrefix("the ") && normalized.count > 4 ? String(normalized.dropFirst(4)) : normalized
    }
}

struct SearchQueryProfile: Sendable {
    let exactKeys: [String]
    let normalized: String
    let fullNormalized: String
    let compact: String
    let tokens: [String]
    let latinized: String?
    let isLatin: Bool
    let quotedPhrases: [[String]]
    let prefixes: [String]
    let suffixes: [String]
    let titleText: String?
    let artistText: String?
    let listKind: SearchEntityKind?
    let listArtist: String?
    let typeHint: SearchEntityKind?
    let fuzzy: SearchFuzzyQuery
    var wantsPlaylists: Bool

    init(query: SearchAnalyzedQuery, intent: SearchIntent) {
        let content = SearchText.normalizedKey(query.contentText)
        let normalized = content.isEmpty ? query.normalized : content
        let tokens = SearchText.tokens(ofNormalized: normalized)
        var exactKeys: [String] = []
        for key in [query.exactKey, SearchText.exactKey(query.contentText)] where !key.isEmpty && !exactKeys.contains(key) {
            exactKeys.append(key)
        }
        self.exactKeys = exactKeys
        self.normalized = normalized
        self.fullNormalized = query.normalized
        self.compact = normalized.filter { $0 != " " }
        self.tokens = tokens
        self.latinized = query.latinized
        self.isLatin = SearchScript.isLatin(query.trimmed)
        self.quotedPhrases = query.quotedPhrases
            .map { SearchText.tokens($0) }
            .filter { !$0.isEmpty }
        if (2...12).contains(tokens.count) {
            self.prefixes = (0...tokens.count).map { tokens[0..<$0].joined(separator: " ") }
            self.suffixes = (0...tokens.count).map { tokens[$0...].joined(separator: " ") }
        } else {
            self.prefixes = []
            self.suffixes = []
        }
        let title = intent.titleText.map(SearchText.normalizedKey).flatMap { $0.isEmpty ? nil : $0 }
        let artist = intent.artistText.map(SearchText.normalizedKey).flatMap { $0.isEmpty ? nil : $0 }
        self.titleText = title
        self.artistText = artist
        self.listKind = intent.listKind
        if intent.listKind != nil {
            let name = artist ?? normalized
            self.listArtist = name.isEmpty ? nil : name
        } else {
            self.listArtist = nil
        }
        self.typeHint = query.typeHint
        self.fuzzy = SearchFuzzyQuery(tokens: tokens, normalized: normalized)
        self.wantsPlaylists = query.typeHint == .playlist || intent.listKind == .playlist
    }
}

struct SearchCandidateFields: Sendable {
    let kind: SearchEntityKind
    let titleExact: String
    let titleNorm: String
    let titleCompact: String
    let titleTokens: [String]
    let titleTokenSet: Set<String>
    let baseTitle: String
    let baseTitleTokenCount: Int
    let hasVersionTags: Bool
    let latinizedTitle: String?
    let isLatin: Bool
    let artistComponents: [String]
    let artistKeys: Set<String>
    let creditedArtistKeys: Set<String>
    let isCatalogPlaylist: Bool
    let artistTokens: Set<String>
    let albumNorm: String
    let albumTokens: Set<String>

    init(entity: SearchEntity) {
        kind = entity.kind
        titleExact = SearchText.exactKey(entity.title)
        let title = SearchText.normalizedKey(entity.title)
        titleNorm = title
        titleCompact = title.filter { $0 != " " }
        let tokens = SearchText.tokens(ofNormalized: title)
        titleTokens = tokens
        titleTokenSet = Set(tokens)
        latinizedTitle = SearchText.latinized(entity.title)
        isLatin = SearchScript.isLatin(entity.title)
        var components: [String] = []
        var credited: [String] = []
        if case .localPlaylist = entity.payload {
            isCatalogPlaylist = false
        } else {
            isCatalogPlaylist = entity.kind == .playlist
        }
        if entity.kind == .song || entity.kind == .album {
            let signature = SearchVersionParser.signature(for: entity.title)
            let base = signature.baseTitle.isEmpty ? title : signature.baseTitle
            baseTitle = base
            baseTitleTokenCount = base == title ? tokens.count : SearchText.tokens(ofNormalized: base).count
            hasVersionTags = !signature.tags.isEmpty
            components = SearchText.artistComponents(entity.artistName)
            credited = components
            for featured in signature.featuredArtists where !components.contains(featured) {
                components.append(featured)
            }
        } else {
            baseTitle = title
            baseTitleTokenCount = tokens.count
            hasVersionTags = false
            if entity.kind == .playlist { components = SearchText.artistComponents(entity.artistName) }
        }
        artistComponents = components
        var creditedKeys = Set(credited)
        for component in credited { creditedKeys.insert(SearchScript.strippingArticle(component)) }
        creditedArtistKeys = creditedKeys
        var keys = Set(components)
        var artistTokens = Set<String>()
        for component in components {
            keys.insert(SearchScript.strippingArticle(component))
            for token in component.split(separator: " ") { artistTokens.insert(String(token)) }
        }
        artistKeys = keys
        self.artistTokens = artistTokens
        let album = entity.kind == .album ? "" : SearchText.normalizedKey(entity.albumName ?? "")
        albumNorm = album
        albumTokens = Set(SearchText.tokens(ofNormalized: album))
    }

    func isCredited(to normalizedName: String) -> Bool {
        guard !normalizedName.isEmpty else { return false }
        return creditedArtistKeys.contains(normalizedName)
            || creditedArtistKeys.contains(SearchScript.strippingArticle(normalizedName))
    }

    func hasArtist(_ normalizedName: String) -> Bool {
        guard !normalizedName.isEmpty else { return false }
        return artistKeys.contains(normalizedName) || artistKeys.contains(SearchScript.strippingArticle(normalizedName))
    }
}
