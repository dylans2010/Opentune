import Foundation
import RecommendationRankingCXX

/// Similarity over real embeddings. Exact cosine top-k is used (the
/// candidate set is already bounded by retrieval), with ties resolved to
/// the earlier input so results are reproducible.
public enum MusicSimilarityEngine {
    public struct Neighbor: Hashable, Sendable {
        public var item: MusicItem
        public var similarity: Double

        public init(item: MusicItem, similarity: Double) {
            self.item = item
            self.similarity = similarity.isFinite ? AffinityMath.clamp(similarity, -1, 1) : 0
        }
    }

    public static func similarity(_ left: MusicEmbedding, _ right: MusicEmbedding) -> Double {
        left.cosineSimilarity(with: right)
    }

    /// The `limit` most similar candidates (same model version and
    /// dimensions). Incompatible embeddings are skipped rather than
    /// compared on meaningless dimensions.
    public static func nearest(
        to query: MusicEmbedding,
        among candidates: [(item: MusicItem, embedding: MusicEmbedding)],
        limit: Int
    ) -> [Neighbor] {
        guard limit > 0, !query.vector.isEmpty else { return [] }
        let compatible = candidates.filter { $0.embedding.isCompatible(with: query) }
        guard !compatible.isEmpty else { return [] }
        let dims = query.vector.count
        var matrix: [Double] = []
        matrix.reserveCapacity(compatible.count * dims)
        for candidate in compatible { matrix.append(contentsOf: candidate.embedding.vector) }

        var indices = [Int32](repeating: -1, count: min(limit, compatible.count))
        var scores = [Double](repeating: 0, count: indices.count)
        let written = query.vector.withUnsafeBufferPointer { queryBuffer in
            matrix.withUnsafeBufferPointer { matrixBuffer in
                indices.withUnsafeMutableBufferPointer { indexBuffer in
                    scores.withUnsafeMutableBufferPointer { scoreBuffer in
                        rk_topk_cosine(
                            queryBuffer.baseAddress,
                            matrixBuffer.baseAddress,
                            compatible.count,
                            dims,
                            indexBuffer.count,
                            indexBuffer.baseAddress,
                            scoreBuffer.baseAddress
                        )
                    }
                }
            }
        }
        guard written > 0 else { return [] }
        return (0..<Int(written)).map { position in
            let index = Int(indices[position])
            return Neighbor(item: compatible[index].item, similarity: scores[position])
        }
    }

    /// Similarity between two catalog items derived from their metadata
    /// (genre/artist/decade fit) when no embedding is available. This is
    /// deliberately weaker and marked by its caller.
    public static func metadataSimilarity(_ left: MusicItem, _ right: MusicItem) -> Double {
        var score = 0.0
        if !left.artistKey.isEmpty && left.artistKey == right.artistKey { score += 0.5 }
        if !left.albumKey.isEmpty && left.albumKey == right.albumKey { score += 0.3 }
        if !left.genreKey.isEmpty && left.genreKey == right.genreKey { score += 0.25 }
        if let leftYear = left.releaseYear, let rightYear = right.releaseYear,
           abs(leftYear - rightYear) <= 2 {
            score += 0.1
        }
        if left.durationSeconds > 0 && right.durationSeconds > 0 {
            let difference = abs(left.durationSeconds - right.durationSeconds)
            score += 0.1 * max(0, 1 - difference / 120)
        }
        return AffinityMath.clamp(score, 0, 1)
    }
}
