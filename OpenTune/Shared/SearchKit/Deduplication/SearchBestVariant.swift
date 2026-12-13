import Foundation

/// Best-variant selection among duplicate entities.
///
/// Given a group of entities describing the same recording, picks the
/// preferred display variant: the untagged album version over live /
/// karaoke / remix variants, a properly labeled remaster over the bare
/// original, the explicit original over the clean edit, and the most
/// complete metadata record overall.
enum SearchBestVariant {
    /// Tags that keep the variant near-primary (deluxe/remaster reissues).
    static let nearPrimaryTags: Set<String> = ["remaster", "deluxe", "anniversary"]

    /// Representative-quality score for one entity.
    static func score(_ entity: SearchEntity) -> Double {
        var score = 0.0
        let signature = SearchVersionParser.signature(for: entity.title)
        if signature.tags.isEmpty {
            score += 0.4
        } else if signature.tags.isSubset(of: nearPrimaryTags) {
            score += 0.35
        } else {
            score += 0.1
        }
        // Original (explicit) version edges out the clean edit.
        score += entity.isExplicit ? 0.05 : 0
        score += 0.3 * SearchRelevanceScorer.completeness(entity)
        if entity.releaseYear != nil { score += 0.05 }
        if entity.isrc != nil { score += 0.1 }
        return min(1, score)
    }

    /// Index of the best representative inside a dup group.
    static func bestIndex(_ entities: [SearchEntity]) -> Int {
        entities.indices.max { score(entities[$0]) < score(entities[$1]) } ?? 0
    }

    /// The best representative entity of a dup group.
    static func best(_ entities: [SearchEntity]) -> SearchEntity? {
        guard !entities.isEmpty else { return nil }
        return entities[bestIndex(entities)]
    }
}
