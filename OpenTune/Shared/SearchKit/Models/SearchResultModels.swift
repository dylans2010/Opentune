import Foundation

enum SearchRelevanceTier: Int, Codable, Hashable, Sendable, CaseIterable, Comparable {
    case verifiedEntity = 0
    case titleAndArtist = 1
    case exactName = 2
    case strongMetadata = 3
    case prefixOrToken = 4
    case fuzzy = 5
    case semantic = 6
    case weak = 7

    static func < (lhs: SearchRelevanceTier, rhs: SearchRelevanceTier) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct SearchRankedResult: Hashable, Identifiable, Sendable {
    var candidate: SearchCandidate
    var tier: SearchRelevanceTier
    var relevance: Double
    var boost: Double

    var id: String { candidate.id }
    var entity: SearchEntity { candidate.entity }
}

enum SearchSectionKind: String, Hashable, Sendable, CaseIterable, Identifiable {
    case songs
    case artists
    case albums
    case playlists
    case radio
    case lyrics
    case metadata

    var id: String { rawValue }

    static func kind(for entityKind: SearchEntityKind) -> SearchSectionKind {
        switch entityKind {
        case .song: return .songs
        case .artist: return .artists
        case .album: return .albums
        case .playlist: return .playlists
        case .radioStation: return .radio
        case .musicMetadata: return .metadata
        }
    }
}

struct SearchSection: Hashable, Identifiable, Sendable {
    var kind: SearchSectionKind
    var results: [SearchRankedResult]

    var id: String { kind.rawValue }
}

enum SearchPhase: String, Hashable, Sendable {
    case idle
    case searching
    case partial
    case complete
}

struct SearchResultsSnapshot: Hashable, Sendable {
    var generation: UInt64
    var queryText: String
    var category: SearchCategory
    var intent: SearchIntent
    var topResult: SearchRankedResult?
    var sections: [SearchSection]
    var phase: SearchPhase
    var isOffline: Bool
    var failedSources: Set<SearchSourceID>
    var canLoadMore: Bool
    var servedFromCache: Bool
    var spellingSuggestion: String?
    var activeFilters: [String] = []

    var isEmpty: Bool { topResult == nil && sections.allSatisfy(\.results.isEmpty) }

    static func idle(generation: UInt64 = 0) -> SearchResultsSnapshot {
        SearchResultsSnapshot(
            generation: generation, queryText: "", category: .all, intent: .general, topResult: nil, sections: [],
            phase: .idle, isOffline: false, failedSources: [], canLoadMore: false, servedFromCache: false,
            spellingSuggestion: nil
        )
    }
}
