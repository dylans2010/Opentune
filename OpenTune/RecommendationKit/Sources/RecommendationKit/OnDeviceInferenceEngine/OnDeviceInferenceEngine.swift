import Foundation

public struct OnDeviceInferenceEngine: Sendable {
    public init() {}

    public func score(
        _ features: RecommendationFeatureVector,
        model: PersonalizationModel
    ) -> Double {
        let usable = model.usable()
        let value = usable.score(features)
        return value.isFinite ? value : 0
    }

    public func rank(
        _ candidates: [(item: MusicItem, features: RecommendationFeatureVector)],
        model: PersonalizationModel
    ) -> [(item: MusicItem, score: Double)] {
        candidates
            .map { (item: $0.item, score: score($0.features, model: model)) }
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.item.id < $1.item.id
            }
    }

    public func confidence(
        for features: RecommendationFeatureVector,
        model: PersonalizationModel
    ) -> Double {
        guard model.trainedExamples >= MusicModelTrainingSystem.minimumTrainingExamples else {
            return 0
        }
        let evidence = AffinityMath.confidence(observations: Double(model.trainedExamples), mass: 60)
        let clarity = AffinityMath.clamp(
            abs(features[.artistAffinity]) * 0.35
                + abs(features[.trackAffinity]) * 0.35
                + features[.liked] * 0.3,
            0, 1
        )
        return AffinityMath.clamp(evidence * (0.4 + 0.6 * clarity), 0, 1)
    }
}
