import Foundation

/// Version-tag demotion/boost rules.
///
/// When the query carries no version tag, tagged variants (live, karaoke,
/// remix, sped-up…) are demoted relative to the studio original; when the
/// query explicitly names a tag, that variant is boosted instead.
enum SearchVersionAdjust {
    /// Tags that almost always mark a non-primary variant.
    static let demotedTags: Set<String> = [
        "live", "karaoke", "remix", "spedup", "slowed", "cover",
        "instrumental", "acapella", "nightcore", "8d", "demo", "session",
    ]
    /// Mildly non-primary tags.
    static let mildTags: Set<String> = [
        "remaster", "acoustic", "radioedit", "edit", "extended",
        "mono", "stereo", "deluxe", "anniversary",
    ]

    /// Multiplicative relevance adjustment for `title` given `query`.
    static func factor(title: String, query: String) -> Double {
        let signature = SearchVersionParser.signature(for: title)
        guard !signature.tags.isEmpty else { return 1.0 }
        let queryTokens = Set(SearchText.tokens(ofNormalized: SearchText.normalizedKey(query)))
        let wanted = signature.tags.intersection(queryTokens)
        let unwanted = signature.tags.subtracting(wanted)
        if !wanted.isEmpty, unwanted.isEmpty { return 1.1 }
        var factor = 1.0
        for tag in unwanted {
            if demotedTags.contains(tag) {
                factor *= 0.55
            } else if mildTags.contains(tag) {
                factor *= 0.8
            } else {
                factor *= 0.9
            }
        }
        return factor
    }

    /// Applies the version adjustment to a ranked list's relevances.
    static func apply(to ranked: [SearchRankedResult], query: String) -> [SearchRankedResult] {
        ranked.map { result in
            var result = result
            let factor = self.factor(title: result.entity.title, query: query)
            if factor != 1.0 {
                result.relevance = SearchRelevanceScorer.clamp(result.relevance * factor)
            }
            return result
        }
    }
}
