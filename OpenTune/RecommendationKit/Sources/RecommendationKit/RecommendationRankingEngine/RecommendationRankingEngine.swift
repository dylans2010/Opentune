import Foundation
import RecommendationRankingCXX

/// Ranks scored candidates through the C++ kernel, which applies the
/// weights, confidence scaling and the artist diversity penalty in one
/// bounded pass. It ranks only; scoring lives in
/// `RecommendationScoringEngine`.
public struct RecommendationRankingEngine: Sendable {
    public struct Ranked: Hashable, Sendable {
        public var item: MusicItem
        public var score: Double
        public var vector: RecommendationFeatureVector

        public init(item: MusicItem, score: Double, vector: RecommendationFeatureVector) {
            self.item = item
            self.score = score
            self.vector = vector
        }
    }

    public init() {}

    public func rank(
        _ candidates: [(item: MusicItem, score: Double, vector: RecommendationFeatureVector)],
        model: PersonalizationModel,
        diversityWeight: Double
    ) -> [Ranked] {
        guard !candidates.isEmpty else { return [] }
        let count = candidates.count
        var matrix = [Double]()
        matrix.reserveCapacity(count * RecommendationFeatureVector.count)
        for candidate in candidates {
            matrix.append(contentsOf: candidate.vector.values)
        }
        let artistKeys = candidates.map { Self.artistHash($0.item) }
        let confidence = candidates.map { candidate -> Double in
            AffinityMath.clamp(1 - abs(candidate.vector[.negative]) * 0.5, 0, 1)
        }
        var indices = [Int32](repeating: -1, count: count)
        var scores = [Double](repeating: 0, count: count)
        let usable = model.usable()
        let status = matrix.withUnsafeBufferPointer { matrixBuffer in
            artistKeys.withUnsafeBufferPointer { keyBuffer in
                confidence.withUnsafeBufferPointer { confidenceBuffer in
                    usable.weights.withUnsafeBufferPointer { weightBuffer in
                        indices.withUnsafeMutableBufferPointer { indexBuffer in
                            scores.withUnsafeMutableBufferPointer { scoreBuffer in
                                rk_rank_candidates(
                                    matrixBuffer.baseAddress,
                                    keyBuffer.baseAddress,
                                    confidenceBuffer.baseAddress,
                                    count,
                                    weightBuffer.baseAddress,
                                    usable.bias,
                                    AffinityMath.clamp(diversityWeight, 0, 1),
                                    scoreBuffer.baseAddress,
                                    indexBuffer.baseAddress,
                                    count
                                )
                            }
                        }
                    }
                }
            }
        }
        guard status == RK_RANK_OK else {
            return candidates
                .sorted {
                    if $0.score != $1.score { return $0.score > $1.score }
                    return $0.item.id < $1.item.id
                }
                .map { Ranked(item: $0.item, score: $0.score, vector: $0.vector) }
        }
        return (0..<count).map { position in
            let index = Int(indices[position])
            let candidate = candidates[index]
            return Ranked(item: candidate.item, score: scores[index], vector: candidate.vector)
        }
    }

    /// A stable 64-bit hash of the artist key, used only for grouping
    /// (and thus for the diversity penalty); the value itself is
    /// meaningless.
    private static func artistHash(_ item: MusicItem) -> UInt64 {
        let key = item.artistKey
        guard !key.isEmpty else { return 0 }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return hash
    }
}
