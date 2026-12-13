import Foundation

struct SearchIntentEngine: Sendable {
    init() {}

    func classify(_ query: SearchAnalyzedQuery, category: SearchCategory, evidence: SearchIntentEvidence) -> SearchIntent {
        var intent = SearchIntent.general
        if !query.isEmpty {
            intent = SearchIntentRules(query: query, evidence: evidence).resolve()
        }
        intent.scope = query.scopeHint
        intent.confidence = min(1, max(0, intent.confidence))
        return Self.applying(category, to: intent)
    }

    static func intentKind(for entityKind: SearchEntityKind) -> SearchIntentKind {
        switch entityKind {
        case .song: return .song
        case .artist: return .artist
        case .album: return .album
        case .playlist: return .playlist
        case .radioStation: return .radio
        case .musicMetadata: return .general
        }
    }

    private static func applying(_ category: SearchCategory, to base: SearchIntent) -> SearchIntent {
        var intent = base
        switch category {
        case .all:
            return intent
        case .lyrics:
            intent.kind = .lyrics
            intent.listKind = .song
            intent.targetKind = nil
            intent.usesSemanticSearch = false
        case .songs, .artists, .albums, .playlists, .radio:
            guard let entityKind = category.entityKind else { return intent }
            intent.listKind = entityKind
            intent.targetKind = entityKind
            switch intent.kind {
            case .general, .artist, .song, .album, .playlist, .radio, .lyrics:
                intent.kind = intentKind(for: entityKind)
            case .combined:
                if entityKind == .artist || entityKind == .radioStation { intent.kind = intentKind(for: entityKind) }
            case .genre, .mood, .releasePeriod, .library, .downloads, .naturalLanguage:
                break
            }
            if entityKind == .radioStation { intent.usesSemanticSearch = false }
        }
        intent.confidence = max(intent.confidence, 0.7)
        return intent
    }
}
