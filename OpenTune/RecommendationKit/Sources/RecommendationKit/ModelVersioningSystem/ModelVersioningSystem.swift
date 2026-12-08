import Foundation

public enum RecommendationPipeline {
    public static let featureVersion = "features-v1"
    public static let pipelineVersion = ModelVersionDescriptor.currentPipelineVersion
}

public struct ModelVersionDescriptor: Hashable, Codable, Sendable {
    public static let currentPipelineVersion = 1

    public var version: Int
    public var objective: RecommendationObjective
    public var featureVersion: String
    public var pipelineVersion: Int
    public var checksum: String
    public var trainedExamples: Int
    public var createdAt: Date

    public init(
        version: Int,
        objective: RecommendationObjective,
        featureVersion: String,
        pipelineVersion: Int = ModelVersionDescriptor.currentPipelineVersion,
        checksum: String,
        trainedExamples: Int,
        createdAt: Date
    ) {
        self.version = version
        self.objective = objective
        self.featureVersion = featureVersion
        self.pipelineVersion = pipelineVersion
        self.checksum = checksum
        self.trainedExamples = trainedExamples
        self.createdAt = createdAt
    }

    public init(model: PersonalizationModel) {
        self.init(
            version: model.version,
            objective: model.objective,
            featureVersion: model.featureVersion,
            checksum: model.checksum,
            trainedExamples: model.trainedExamples,
            createdAt: model.updatedAt
        )
    }
}

public enum ModelCompatibility: String, Hashable, Sendable {
    case compatible
    case wrongObjective
    case wrongFeatureSchema
    case wrongPipelineVersion
    case corruptWeights
}

public enum ModelVersioningSystem {
    public static func compatibility(
        of model: PersonalizationModel,
        expectedObjective: RecommendationObjective,
        expectedFeatureVersion: String,
        expectedPipelineVersion: Int = ModelVersionDescriptor.currentPipelineVersion
    ) -> ModelCompatibility {
        if model.objective != expectedObjective { return .wrongObjective }
        if model.featureVersion != expectedFeatureVersion { return .wrongFeatureSchema }
        if model.pipelineVersion != expectedPipelineVersion { return .wrongPipelineVersion }
        if model.weights.count != RecommendationFeatureVector.count { return .corruptWeights }
        let finite = model.weights.allSatisfy {
            $0.isFinite && $0 >= -4 && $0 <= 4
        }
        return finite && model.bias.isFinite ? .compatible : .corruptWeights
    }

    public static func isNewer(_ candidate: PersonalizationModel, than current: PersonalizationModel) -> Bool {
        candidate.version > current.version
            && candidate.trainedExamples >= current.trainedExamples
    }

    public static func best(
        in models: [PersonalizationModel],
        objective: RecommendationObjective,
        featureVersion: String
    ) -> PersonalizationModel? {
        models
            .filter {
                compatibility(
                    of: $0,
                    expectedObjective: objective,
                    expectedFeatureVersion: featureVersion
                ) == .compatible
            }
            .max {
                if $0.version != $1.version { return $0.version < $1.version }
                return $0.trainedExamples < $1.trainedExamples
            }
    }
}
