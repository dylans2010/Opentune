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
        // Validates against the pipeline's expected schema, not the
        // model's own values, so a model built for a different feature
        // order or pipeline is rejected instead of reinterpreted.
        let compatibility = ModelVersioningSystem.compatibility(
            of: model,
            expectedObjective: model.objective,
            expectedFeatureVersion: RecommendationPipeline.featureVersion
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
        guard let stored = models[objective]?.first(where: { $0.model.version == version }) else {
            return nil
        }
        // The stored descriptor records the checksum at registration; a
        // model whose weights no longer match it is treated as corrupt
        // instead of served. The invalid version is dropped.
        guard stored.descriptor.checksum == stored.model.checksum else {
            models[objective]?.removeAll { $0.model.version == version }
            active[objective] = nil
            return nil
        }
        return stored.model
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
                    expectedFeatureVersion: RecommendationPipeline.featureVersion
                ) == .compatible
            }.count
            return (objective, valid, versions.count - valid)
        }
    }

    public func purge() {
        models.removeAll()
        active.removeAll()
    }

    /// Removes every stored and active model of one objective, so the
    /// delete path purges a target without touching other objectives.
    public func purge(objective: RecommendationObjective) {
        models.removeValue(forKey: objective)
        active.removeValue(forKey: objective)
    }

    public var modelCount: Int {
        models.values.reduce(0) { $0 + $1.count }
    }
}
