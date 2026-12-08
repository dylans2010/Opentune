import Foundation

public enum RecommendationFramework {
    public static let version = "1.0.0"

    public static var schemaVersion: Int {
        RecommendationLearningSnapshot.currentSchemaVersion
    }

    public static let featureVersion = "features-v1"

    public static func makeSystem(
        catalog: any RecommendationCatalog,
        storage: any RecommendationStorageLocation,
        scopeIdentifier: String,
        logger: any RecommendationLogger = NoRecommendationLogger(),
        scheduler: any RecommendationWorkScheduler = InlineRecommendationWorkScheduler()
    ) -> MusicRecommendationsSystem {
        MusicRecommendationsSystem.make(
            catalog: catalog,
            storage: storage,
            scopeIdentifier: scopeIdentifier,
            logger: logger,
            scheduler: scheduler
        )
    }
}
