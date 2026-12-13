import Foundation

/// Where a suggestion ultimately came from — a broader vocabulary than the raw
/// `SearchSuggestion.Origin` so UI layers can tag trending or corrected entries.
enum SearchSuggestionProvenance: String, Codable, Hashable, Sendable, CaseIterable {
    case history
    case library
    case index
    case remoteProvider
    case trending
    case corrected

    init(_ origin: SearchSuggestion.Origin) {
        switch origin {
        case .history: self = .history
        case .library: self = .library
        case .index: self = .index
        case .provider: self = .remoteProvider
        }
    }
}

/// How a suggestion row should look, derived only from its provenance.
struct SearchSuggestionDisplayMetadata: Hashable, Sendable {
    /// SF Symbol name the row should render ahead of the text.
    var symbolName: String
    /// Whether a small origin badge should be shown next to the text.
    var showsOriginBadge: Bool
    var accessibilityHint: String
    /// Tie-break multiplier a consumer may apply to same-relevance suggestions.
    var rankWeight: Double
}

extension SearchSuggestionProvenance {
    var metadata: SearchSuggestionDisplayMetadata {
        switch self {
        case .history:
            return SearchSuggestionDisplayMetadata(
                symbolName: "clock", showsOriginBadge: false,
                accessibilityHint: "Recent search", rankWeight: 1.1
            )
        case .library:
            return SearchSuggestionDisplayMetadata(
                symbolName: "music.note", showsOriginBadge: false,
                accessibilityHint: "From your library", rankWeight: 1.0
            )
        case .index:
            return SearchSuggestionDisplayMetadata(
                symbolName: "magnifyingglass", showsOriginBadge: false,
                accessibilityHint: "Suggested", rankWeight: 1.0
            )
        case .remoteProvider:
            return SearchSuggestionDisplayMetadata(
                symbolName: "globe", showsOriginBadge: false,
                accessibilityHint: "From the catalog", rankWeight: 0.95
            )
        case .trending:
            return SearchSuggestionDisplayMetadata(
                symbolName: "flame", showsOriginBadge: true,
                accessibilityHint: "Trending search", rankWeight: 1.05
            )
        case .corrected:
            return SearchSuggestionDisplayMetadata(
                symbolName: "checkmark", showsOriginBadge: true,
                accessibilityHint: "Spelling corrected", rankWeight: 0.9
            )
        }
    }
}
