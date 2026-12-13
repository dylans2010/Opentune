import Foundation

/// Token-overlap scoring between a semantic seed text and entity fields.
///
/// `SemanticSeedMatcher` ranks songs against a seed ("similar to X");
/// this provides a standalone weighted overlap — title hits count double
/// over artist/album hits — reusable for rescoring and diagnostics.
enum SemanticSeedOverlap {
    /// Weighted Jaccard-style overlap of the seed's token set with the
    /// entity's title/artist/album token sets, in [0, 1].
    static func score(seed: String, entity: SearchEntity) -> Double {
        let seedTokens = Set(SearchText.tokens(seed))
        guard !seedTokens.isEmpty else { return 0 }
        let title = Set(SearchText.tokens(entity.title))
        let artist = Set(SearchText.tokens(entity.artistName))
        let album = Set(SearchText.tokens(entity.albumName ?? ""))
        let titleHits = seedTokens.intersection(title).count
        let artistHits = seedTokens.intersection(artist).count
        let albumHits = seedTokens.intersection(album).count
        let weighted = 2 * titleHits + artistHits + albumHits
        let possible = 2 * seedTokens.count
        return min(1, Double(weighted) / Double(max(possible, 1)))
    }

    /// Rescores semantic candidates by seed overlap, keeping the better
    /// of the provider score and the overlap score.
    static func rescore(_ candidates: [SearchCandidate], seed: String) -> [SearchCandidate] {
        candidates.map { candidate in
            var candidate = candidate
            let overlap = score(seed: seed, entity: candidate.entity)
            if overlap > 0 {
                candidate.semanticScore = max(candidate.semanticScore ?? 0, overlap)
            }
            return candidate
        }
    }
}
