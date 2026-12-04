import Foundation
import RecommendationRankingCXX

/// The trainable parameters of one user's ranking model. It starts from
/// the documented objective defaults and is improved only by real
/// feedback through the incremental trainer; it never contains
/// hardcoded per-user recommendations.
public struct PersonalizationModel: Hashable, Codable, Sendable {
    public var version: Int
    public var objective: RecommendationObjective
    public var weights: [Double]
    public var bias: Double
    public var trainedExamples: Int
    public var updatedAt: Date
    public var featureVersion: String
    public var pipelineVersion: Int

    public init(
        version: Int = 1,
        objective: RecommendationObjective,
        weights: [Double],
        bias: Double = 0,
        trainedExamples: Int = 0,
        updatedAt: Date = Date(),
        featureVersion: String = RecommendationPipeline.featureVersion,
        pipelineVersion: Int = RecommendationPipeline.pipelineVersion
    ) {
        self.version = max(1, version)
        self.objective = objective
        let sanitized = weights.map { $0.isFinite ? min(max($0, -4), 4) : 0 }
        self.weights = Self.fit(sanitized, count: RecommendationFeatureVector.count)
        self.bias = bias.isFinite ? min(max(bias, -4), 4) : 0
        self.trainedExamples = max(0, trainedExamples)
        self.updatedAt = updatedAt
        self.featureVersion = featureVersion
        self.pipelineVersion = pipelineVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = max(1, try container.decodeIfPresent(Int.self, forKey: .version) ?? 1)
        objective = try container.decodeIfPresent(RecommendationObjective.self, forKey: .objective) ?? .forYou
        let decodedWeights = try container.decodeIfPresent([Double].self, forKey: .weights) ?? []
        weights = Self.fit(decodedWeights.map { $0.isFinite ? $0 : 0 }, count: RecommendationFeatureVector.count)
        let decodedBias = try container.decodeIfPresent(Double.self, forKey: .bias) ?? 0
        bias = decodedBias.isFinite ? decodedBias : 0
        trainedExamples = max(0, try container.decodeIfPresent(Int.self, forKey: .trainedExamples) ?? 0)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        featureVersion = try container.decodeIfPresent(String.self, forKey: .featureVersion)
            ?? RecommendationPipeline.featureVersion
        pipelineVersion = try container.decodeIfPresent(Int.self, forKey: .pipelineVersion)
            ?? RecommendationPipeline.pipelineVersion
    }

    /// An untrained model using the documented objective defaults.
    public static func untrained(
        objective: RecommendationObjective,
        version: Int = 1,
        updatedAt: Date = Date()
    ) -> PersonalizationModel {
        var weights = [Double](repeating: 0, count: RecommendationFeatureVector.count)
        var bias = 0.0
        weights.withUnsafeMutableBufferPointer { buffer in
            rk_default_weights(objective.nativeIdentifier, buffer.baseAddress, &bias)
        }
        // `rk_default_weights` reports no status, so its output is
        // validated instead: a malformed default set falls back to the
        // documented zero weights rather than an undefined model.
        if weights.count != RecommendationFeatureVector.count
            || !weights.allSatisfy(\.isFinite) || !bias.isFinite {
            weights = [Double](repeating: 0, count: RecommendationFeatureVector.count)
            bias = 0
        }
        return PersonalizationModel(
            version: version,
            objective: objective,
            weights: weights,
            bias: bias,
            trainedExamples: 0,
            updatedAt: updatedAt
        )
    }

    public func score(_ features: RecommendationFeatureVector) -> Double {
        guard features.values.count == weights.count else { return bias }
        var value = bias
        for index in 0..<weights.count { value += weights[index] * features.values[index] }
        return value.isFinite ? value : 0
    }

    /// A trained model is only used once it has seen the same number of
    /// real examples the trainer requires before training at all, so no
    /// model is ever trained, version-bumped and persisted while being
    /// silently ignored at ranking time.
    public func usable(
        minimumExamples: Int = MusicModelTrainingSystem.minimumTrainingExamples
    ) -> PersonalizationModel {
        trainedExamples >= minimumExamples
            ? self
            : .untrained(objective: objective, version: version, updatedAt: updatedAt)
    }

    public var checksum: String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for weight in weights {
            let bits = weight.bitPattern
            for shift in stride(from: 56, through: 0, by: -8) {
                hash ^= (bits >> UInt64(shift)) & 0xFF
                hash = hash &* 1_099_511_628_211
            }
        }
        return String(hash, radix: 16)
    }

    private static func fit(_ values: [Double], count: Int) -> [Double] {
        if values.count == count { return values }
        if values.count > count { return Array(values.prefix(count)) }
        return values + [Double](repeating: 0, count: count - values.count)
    }
}
