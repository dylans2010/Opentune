import Foundation

/// Holds the user's trained models. A new model is only activated after
/// it passes integrity and compatibility checks; the previous model is
/// retained so a bad update can be rolled back instead of replacing a
/// working model.
public actor RecommendationModelRegistry {
    private struct StoredModel {
        var model: PersonalizationModel
        var descriptor: ModelVersionDescriptor
    }

    private var models: [RecommendationObjective: [StoredModel]] = [:]
    private var active: [RecommendationObjective: Int] = [:]
    private let maximumVersionsPerObjective: Int

    public init(maximumVersionsPerObjective: Int = 6) {
        self.maximumVersionsPerObjective = max(2, maximumVersionsPerObjective)
    }

    /// Registers a model. `activate` defaults to true; the model is
    /// rejected when it fails compatibility or integrity checks.
    @discardableResult
    public func register(
        _ model: PersonalizationModel,
        activating activate: Bool = true
    ) -> ModelCompatibility {
        let compatibility = ModelVersioningSystem.compatibility(
            of: model,
            expectedObjective: model.objective,
            expectedFeatureVersion: model.featureVersion
        )
        guard compatibility == .compatible else { return compatibility }

        var versions = models[model.objective] ?? []
        if let index = versions.firstIndex(where: { $0.model.version == model.version }) {
            guard versions[index].model.checksum == model.checksum else {
                // Same version, different weights: refuse to silently
                // overwrite a training result.
                return .corruptWeights
            }
            versions[index] = StoredModel(model: model, descriptor: ModelVersionDescriptor(model: model))
        } else {
            versions.append(StoredModel(model: model, descriptor: ModelVersionDescriptor(model: model)))
        }
        versions.sort { $0.model.version < $1.model.version }
        if versions.count > maximumVersionsPerObjective {
            versions.removeFirst(versions.count - maximumVersionsPerObjective)
        }
        models[model.objective] = versions
        if activate {
            active[model.objective] = model.version
        }
        return .compatible
    }

    public func activeModel(for objective: RecommendationObjective) -> PersonalizationModel? {
        guard let version = active[objective] else { return nil }
        return models[objective]?.first { $0.model.version == version }?.model
    }

    public func model(objective: RecommendationObjective, version: Int) -> PersonalizationModel? {
        models[objective]?.first { $0.model.version == version }?.model
    }

    public func versions(for objective: RecommendationObjective) -> [ModelVersionDescriptor] {
        (models[objective] ?? []).map(\.descriptor)
    }

    /// Rolls back to an earlier version. Returns false when the version
    /// is unknown.
    @discardableResult
    public func rollback(objective: RecommendationObjective, to version: Int) -> Bool {
        guard models[objective]?.contains(where: { $0.model.version == version }) == true else { return false }
        active[objective] = version
        return true
    }

    public func integrityReport() -> [(objective: RecommendationObjective, valid: Int, invalid: Int)] {
        models.map { objective, versions in
            let valid = versions.filter {
                ModelVersioningSystem.compatibility(
                    of: $0.model,
                    expectedObjective: objective,
                    expectedFeatureVersion: $0.model.featureVersion
                ) == .compatible
            }.count
            return (objective, valid, versions.count - valid)
        }
    }

    public func purge() {
        models.removeAll()
        active.removeAll()
    }

    public var modelCount: Int {
        models.values.reduce(0) { $0 + $1.count }
    }
}
