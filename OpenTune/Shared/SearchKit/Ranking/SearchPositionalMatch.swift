import Foundation

/// Position-aware text match quality.
///
/// Ranks a match by WHERE the query lands inside the entity's fields:
/// a prefix hit on the title outranks a word-boundary hit, which outranks
/// a raw substring hit, which outranks artist/album-only coverage.
struct SearchPositionalMatch: Sendable {
    enum Class: Int, Sendable {
        case titlePrefix = 0
        case titleWordBoundary = 1
        case titleSubstring = 2
        case artistPrefix = 3
        case albumPrefix = 4
        case none = 5

        var baseScore: Double {
            switch self {
            case .titlePrefix: return 1.0
            case .titleWordBoundary: return 0.8
            case .titleSubstring: return 0.55
            case .artistPrefix: return 0.5
            case .albumPrefix: return 0.4
            case .none: return 0
            }
        }
    }

    var matchClass: Class
    /// Share of the matched field covered by the query, in [0, 1].
    var coverage: Double
    var score: Double

    /// Classifies a normalized query against an entity's fields, trying
    /// the strongest field first (title, then artists, then album).
    static func classify(query normalized: String, entity: SearchEntity) -> SearchPositionalMatch {
        guard !normalized.isEmpty else {
            return SearchPositionalMatch(matchClass: .none, coverage: 0, score: 0)
        }
        let title = SearchText.normalizedKey(entity.title)
        if let match = against(
            normalized, field: title, prefixClass: .titlePrefix,
            boundaryClass: .titleWordBoundary, substringClass: .titleSubstring
        ) {
            return match
        }
        for artist in SearchText.artistComponents(entity.artistName) {
            if artist.hasPrefix(normalized) {
                let coverage = min(1, Double(normalized.count) / Double(max(artist.count, 1)))
                return SearchPositionalMatch(
                    matchClass: .artistPrefix, coverage: coverage,
                    score: Class.artistPrefix.baseScore * (0.5 + 0.5 * coverage)
                )
            }
        }
        let album = SearchText.normalizedKey(entity.albumName ?? "")
        if !album.isEmpty, album.hasPrefix(normalized) {
            let coverage = min(1, Double(normalized.count) / Double(album.count))
            return SearchPositionalMatch(
                matchClass: .albumPrefix, coverage: coverage,
                score: Class.albumPrefix.baseScore * (0.5 + 0.5 * coverage)
            )
        }
        return SearchPositionalMatch(matchClass: .none, coverage: 0, score: 0)
    }

    private static func against(
        _ query: String, field: String, prefixClass: Class, boundaryClass: Class, substringClass: Class
    ) -> SearchPositionalMatch? {
        guard !field.isEmpty else { return nil }
        let coverage = min(1, Double(query.count) / Double(field.count))
        if field.hasPrefix(query) {
            return SearchPositionalMatch(
                matchClass: prefixClass, coverage: coverage,
                score: prefixClass.baseScore * (0.5 + 0.5 * coverage)
            )
        }
        if field.contains(" " + query) {
            return SearchPositionalMatch(
                matchClass: boundaryClass, coverage: coverage,
                score: boundaryClass.baseScore * (0.5 + 0.5 * coverage)
            )
        }
        if field.contains(query) {
            return SearchPositionalMatch(
                matchClass: substringClass, coverage: coverage, score: substringClass.baseScore * coverage
            )
        }
        return nil
    }
}
