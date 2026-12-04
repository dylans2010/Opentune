import Foundation
import RecommendationRankingCXX

/// Which stage owns the diversity pass for a ranking call. Exactly one
/// stage applies diversity: the native kernel (`kernel`, the legacy
/// default) or `RecommendationDiversityEngine` (`swift`). Selecting
/// `swift` calls the kernel with its diversity weighting disabled, so the
/// pass is never applied twice.
public enum RankingDiversityStage: String, Hashable, Sendable {
    case kernel
    case swift
}

/// Ranks scored candidates through the C++ kernel, which applies the
/// weights, confidence scaling and the artist diversity penalty in one
/// bounded pass. It ranks only; scoring lives in
/// `RecommendationScoringEngine`. The returned order is sorted by the
/// returned `score`, so a result's displayed score always explains its
/// position.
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

    /// The outcome of one ranking call, including whether the Swift
    /// fallback had to be used after a kernel failure. The fallback is
    /// reported instead of being silent.
    public struct RankingOutcome: Hashable, Sendable {
        public var ranked: [Ranked]
        public var usedFallback: Bool
        public var diversityStage: RankingDiversityStage

        public init(ranked: [Ranked], usedFallback: Bool, diversityStage: RankingDiversityStage) {
            self.ranked = ranked
            self.usedFallback = usedFallback
            self.diversityStage = diversityStage
        }
    }

    public init() {}

    public func rank(
        _ candidates: [(item: MusicItem, score: Double, vector: RecommendationFeatureVector)],
        model: PersonalizationModel,
        diversityWeight: Double
    ) -> [Ranked] {
        rankWithDiagnostics(
            candidates,
            model: model,
            diversityWeight: diversityWeight
        ).ranked
    }

    /// Ranks the candidates, optionally letting the Swift diversity engine
    /// own the only diversity pass. A kernel failure falls back to the
    /// Swift scoring + diversity path and reports it through
    /// `usedFallback` (never a silent downgrade).
    public func rankWithDiagnostics(
        _ candidates: [(item: MusicItem, score: Double, vector: RecommendationFeatureVector)],
        model: PersonalizationModel,
        diversityWeight: Double,
        diversity: RankingDiversityStage = .kernel,
        policy: RecommendationPolicy? = nil,
        recentlyRecommended: Set<String> = [],
        sequentialAlbumKeys: Set<String> = []
    ) -> RankingOutcome {
        guard !candidates.isEmpty else {
            return RankingOutcome(ranked: [], usedFallback: false, diversityStage: diversity)
        }
        if diversity == .swift {
            return RankingOutcome(
                ranked: swiftRanking(
                    candidates,
                    model: model,
                    diversityWeight: diversityWeight,
                    policy: policy,
                    recentlyRecommended: recentlyRecommended,
                    sequentialAlbumKeys: sequentialAlbumKeys
                ),
                usedFallback: false,
                diversityStage: .swift
            )
        }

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
        let kernelWeight = AffinityMath.clamp(diversityWeight, 0, 1)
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
                                    kernelWeight,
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
            return RankingOutcome(
                ranked: swiftRanking(
                    candidates,
                    model: model,
                    diversityWeight: diversityWeight,
                    policy: policy,
                    recentlyRecommended: recentlyRecommended,
                    sequentialAlbumKeys: sequentialAlbumKeys
                ),
                usedFallback: true,
                diversityStage: .swift
            )
        }

        var ranked: [Ranked] = []
        ranked.reserveCapacity(count)
        for position in 0..<count {
            let candidate = candidates[Int(indices[position])]
            ranked.append(Ranked(item: candidate.item, score: scores[position], vector: candidate.vector))
        }
        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.item.id < rhs.item.id
        }
        return RankingOutcome(ranked: ranked, usedFallback: false, diversityStage: .kernel)
    }

    /// The Swift path: confidence-scaled model scores, then exactly one
    /// diversity pass that also produces the final score.
    private func swiftRanking(
        _ candidates: [(item: MusicItem, score: Double, vector: RecommendationFeatureVector)],
        model: PersonalizationModel,
        diversityWeight: Double,
        policy: RecommendationPolicy?,
        recentlyRecommended: Set<String>,
        sequentialAlbumKeys: Set<String> = []
    ) -> [Ranked] {
        let usable = model.usable()
        let scored = candidates.map { candidate -> Ranked in
            let raw = candidate.score.isFinite ? candidate.score : usable.score(candidate.vector)
            let negative = AffinityMath.clamp(abs(candidate.vector[.negative]), 0, 1)
            let confidence = AffinityMath.clamp(1 - negative * 0.5, 0, 1)
            let value = raw.isFinite ? raw * confidence : 0
            return Ranked(item: candidate.item, score: value, vector: candidate.vector)
        }
        .sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.item.id < rhs.item.id
        }

        let effective = policy ?? RecommendationPolicy(objective: .forYou, diversityWeight: diversityWeight)
        let narrow = effective.objective == .similar
        let ranked = RecommendationDiversityEngine().rerankWithScores(
            scored,
            limit: scored.count,
            policy: effective,
            weights: narrow ? .narrow : .init(),
            recentlyRecommended: recentlyRecommended,
            sequentialAlbumKeys: sequentialAlbumKeys
        )
        return ranked.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.item.id < rhs.item.id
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
