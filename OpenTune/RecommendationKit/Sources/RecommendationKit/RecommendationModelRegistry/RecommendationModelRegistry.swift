import Foundation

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

    @discardableResult
    public func register(
        _ model: PersonalizationModel,
        activating activate: Bool = true
    ) -> ModelCompatibility {
        let compatibility = ModelVersioningSystem.compatibility(
            of: model,
            expectedObjective: model.objective,
            expectedFeatureVersion: RecommendationPipeline.featureVersion
        )
        guard compatibility == .compatible else { return compatibility }

        var versions = models[model.objective] ?? []
        if let index = versions.firstIndex(where: { $0.model.version == model.version }) {
            guard versions[index].model.checksum == model.checksum else {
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

    public func purge(objective: RecommendationObjective) {
        models.removeValue(forKey: objective)
        active.removeValue(forKey: objective)
    }

    public var modelCount: Int {
        models.values.reduce(0) { $0 + $1.count }
    }
}
