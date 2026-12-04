import Foundation
import RecommendationRankingCXX

/// Algorithm choices that solve concrete recommendation problems:
/// a content-based ranker, a deterministic k-means clustering pass for
/// diversity, a seeded epsilon-greedy exploration policy, and a Bayesian
/// preference estimate that avoids overreacting to a single observation.
///
/// Each is independent and configurable; none is added merely to grow the
/// file count.
public struct PersonalizationAlgorithmEngine: Sendable {
    public init() {}

    /// Content-based ranking from embedding similarity plus learned
    /// affinity. Used where interactions are too sparse for a learned
    /// model.
    public func contentBasedScore(
        similarity: Double,
        profileAffinity: Double,
        exploration: Double
    ) -> Double {
        0.65 * AffinityMath.clamp(similarity, 0, 1)
            + 0.25 * AffinityMath.clamp(profileAffinity, -1, 1)
            + 0.10 * AffinityMath.clamp(exploration, 0, 1)
    }

    /// Deterministic k-means over embeddings (farthest-first seeding)
    /// for cluster-based diversification. Returns one cluster label per
    /// input.
    public func clusters(
        embeddings: [MusicEmbedding],
        k: Int,
        iterations: Int = 12
    ) -> [Int] {
        guard !embeddings.isEmpty, k > 0 else { return [] }
        let dims = embeddings[0].vector.count
        guard dims > 0, embeddings.allSatisfy({ $0.vector.count == dims }) else { return [] }
        var matrix: [Double] = []
        matrix.reserveCapacity(embeddings.count * dims)
        for embedding in embeddings { matrix.append(contentsOf: embedding.vector) }
        let clusterCount = min(k, embeddings.count)
        var assignments = [UInt64](repeating: 0, count: embeddings.count)
        var centroids = [Double](repeating: 0, count: clusterCount * dims)
        let status = matrix.withUnsafeBufferPointer { matrixBuffer in
            assignments.withUnsafeMutableBufferPointer { assignmentBuffer in
                centroids.withUnsafeMutableBufferPointer { centroidBuffer in
                    rk_kmeans(
                        matrixBuffer.baseAddress,
                        embeddings.count,
                        dims,
                        clusterCount,
                        iterations,
                        assignmentBuffer.baseAddress,
                        centroidBuffer.baseAddress
                    )
                }
            }
        }
        guard status == RK_RANK_OK else { return [] }
        return assignments.map(Int.init)
    }

    /// Per-user discovery tolerance → exploration rate.
    public func explorationRate(
        policy: RecommendationPolicy,
        profile: UserMusicProfile
    ) -> Double {
        let learned = 0.5 * profile.discoveryTolerance + 0.5 * policy.explorationRate
        return AffinityMath.clamp(learned, 0, 0.5)
    }

    /// Epsilon-greedy selection: with probability `epsilon` the index is
    /// chosen uniformly from the eligible range, otherwise the best
    /// scored candidate wins. The generator is seeded so a session is
    /// reproducible in tests.
    public func epsilonGreedyIndex(
        scores: [Double],
        epsilon: Double,
        seeded generator: inout SeededGenerator
    ) -> Int? {
        guard !scores.isEmpty else { return nil }
        let rate = AffinityMath.clamp(epsilon, 0, 1)
        if Double.random(in: 0..<1, using: &generator) < rate {
            return Int.random(in: 0..<scores.count, using: &generator)
        }
        var best = 0
        for index in scores.indices where scores[index] > scores[best] {
            best = index
        }
        return best
    }

    /// Smoothed preference estimate: a single completion never yields
    /// full confidence, and a single skip never yields a hard dislike.
    public func bayesianPreference(
        positive: Int,
        negative: Int,
        prior: Double = 0
    ) -> Double {
        let alpha = 1 + max(0, positive)
        let beta = 1 + max(0, negative)
        let mean = Double(alpha) / Double(alpha + beta)
        return AffinityMath.clamp(0.5 * prior + (mean - 0.5), -1, 1)
    }
}

/// A small deterministic SplitMix64 generator, used only for controlled
/// exploration (never for ranking ties).
public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public init(seed: String) {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        state = hash
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
