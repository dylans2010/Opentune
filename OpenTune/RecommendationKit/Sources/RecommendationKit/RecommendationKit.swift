import Foundation

// RecommendationKit — the on-device music learning, personalization and
// recommendation framework for OpenTune.
//
// Architecture (each directory owns one responsibility):
//
//   Learning
//     ListeningEventSystem          structured, duplicate-safe events
//     ListeningSessionSystem        session segmentation and summaries
//     ListeningPatternEngine        recurring behaviour patterns
//     MusicBehaviorLearningSystem   event → reliable behavioural signals
//     UserMusicLearningSystem       the only profile writer
//     UserMusicProfileSystem        decayed affinity tables + profile
//     MusicPreferenceEngine         multi-timescale preference reads
//     ListeningIntentEngine         intent inference from behaviour
//     TemporalIntelligenceEngine    per-hour preference learning
//     ContextualIntelligenceSystem  explicit listening-context learning
//     MusicAffinityEngine           decay/confidence/blend arithmetic
//
//   Content intelligence
//     TrackIntelligenceSystem       per-track knowledge + rediscovery pool
//     ArtistIntelligenceSystem      per-artist knowledge + seed selection
//     AlbumIntelligenceSystem       album-level knowledge
//     GenreIntelligenceSystem       genre/subgenre knowledge
//     MusicFeatureExtractionEngine  numeric features with presence masks
//     AudioIntelligenceEngine       async acoustic analysis (C kernel)
//     MusicEmbeddingEngine          deterministic hashed embeddings
//     MusicSimilarityEngine         cosine similarity + exact top-k
//     MusicRelationshipGraph        bounded relationship graph
//
//   Recommendation
//     CandidateRetrievalEngine      bounded provider-driven retrieval
//     MusicDiscoveryEngine          unfamiliar-but-relevant candidates
//     MusicRediscoveryEngine        previously loved, not recent
//     ColdStartLearningSystem       transparent cold-start candidates
//     OfflineRecommendationEngine   downloaded-only candidates
//     MusicSequencePredictionEngine learned transition likelihoods
//     NegativeLearningSystem        reliable negative evidence
//     RecommendationScoringEngine   feature vectors + scores
//     RecommendationRankingEngine   C++ ranking kernel bridge
//     RecommendationDiversityEngine artist/album/genre diversification
//     RecommendationExplanationEngine grounded explanations
//     RecommendationOrchestrator    the full pipeline
//     MusicRecommendationsSystem    per-consumer unified facade
//     MusicRecommendationEngine     pluggable engine API
//
//   Learning loop
//     ContinuousLearningSystem      event batching + scheduled training
//     RecommendationFeedbackSystem  lifecycle + exposure tracking
//     PersonalizationModelTrainer   examples → objective model
//     IncrementalModelTrainer       pairwise logistic kernel bridge
//     UserModelTrainer              per-user, sufficiency-gated training
//     MusicModelTrainingSystem      training orchestration
//     RecommendationModelRegistry  integrity-checked active models
//     ModelVersioningSystem         version/compatibility descriptors
//
//   Operations
//     RecommendationPersistenceSystem atomic, schema-versioned storage
//     RecommendationCacheSystem       precisely invalidated bundles
//     RecommendationPrivacySystem     local-only, real deletion
//     RecommendationDiagnosticsSystem operational measurements
//     IndividualPersonalizationSystem per-user isolation
//     PersonalizationAlgorithmEngine  algorithm family
//     OnDeviceInferenceEngine         local inference
//     PredictiveRecommendationSystem  prefetched predictions
//     RecommendationEvaluationSystem  chronological holdout evaluation
//     RecommendationMetricsSystem     precision/recall/NDCG/MRR/coverage
//     RecommendationExperimentSystem  gated offline experiments
//
// Native targets:
//   RecommendationNative      C11 numerical + audio kernels
//   RecommendationRankingCXX  C++17 ranking/similarity/training/clustering
//
// Migration status: Quick Picks is the surface served by this package
// today; every other consumer still runs the legacy stack until its
// replacement here is verified. Subsystems listed above that have no
// production caller yet (track/album/temporal intelligence, embeddings,
// relationship graph, prediction, the algorithm family) are compiled but
// not on the production path; see Documentation/MigrationInventory.md.
//
// The package imports neither OpenTuneCore nor any application target.
// The application integrates it through
// `OpenTune/Intelligence/UserMusicRecommendationManager.swift`.

public enum RecommendationFramework {
    /// The framework's semantic version.
    public static let version = "1.0.0"

    /// The persisted schema version this build writes.
    public static var schemaVersion: Int {
        RecommendationLearningSnapshot.currentSchemaVersion
    }

    /// The feature schema the models are trained on.
    public static let featureVersion = "features-v1"

    /// Builds a ready-to-start system for one user scope.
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
