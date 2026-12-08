# RecommendationKit

`RecommendationKit` is Listenify's on-device music learning,
personalization and recommendation framework. It is an independent local
Swift package (`OpenTune/RecommendationKit`); it imports neither
`OpenTuneCore` nor any application target, and the app/Core depend on it,
never the reverse.

## Targets

| Target | Language | Responsibility |
| --- | --- | --- |
| `RecommendationKit` | Swift 6 | Public API, learning, ranking pipeline, persistence |
| `RecommendationNative` | C11 | Numerical and audio-analysis kernels |
| `RecommendationRankingCXX` | C++17 | Ranking, top-k similarity, pairwise training, k-means |

All Swift↔C/C++ boundaries are plain C ABI: no pointers, C++ types or
exceptions cross the public Swift API. The public API is Swift-native.

## Architecture

```
Learning
  ListeningEventSystem          structured, duplicate-safe listening events
  ListeningSessionSystem        session segmentation and summaries
  ListeningPatternEngine        recurring behaviour patterns
  MusicBehaviorLearningSystem   event → behavioural signals with reliability
  UserMusicLearningSystem       the only writer of the user profile
  UserMusicProfileSystem        decayed affinity tables and the profile
  MusicPreferenceEngine         multi-timescale preference reads
  ListeningIntentEngine         intent inference from observed behaviour
  TemporalIntelligenceEngine    per-hour preference learning
  ContextualIntelligenceSystem  explicit listening-context learning
  MusicAffinityEngine           decay/confidence/blend arithmetic

Content intelligence
  TrackIntelligenceSystem       per-track knowledge, rediscovery pool
  ArtistIntelligenceSystem      per-artist knowledge, seed selection
  AlbumIntelligenceSystem       album-level knowledge
  GenreIntelligenceSystem       genre/subgenre knowledge (real paths)
  MusicFeatureExtractionEngine  numeric features with presence masks
  AudioIntelligenceEngine       async acoustic analysis (C kernel)
  MusicEmbeddingEngine          deterministic hashed embeddings
  MusicSimilarityEngine         cosine similarity and exact top-k
  MusicRelationshipGraph        bounded relationship graph

Recommendation
  CandidateRetrievalEngine      bounded provider-driven retrieval
  MusicDiscoveryEngine          unfamiliar but relevant candidates
  MusicRediscoveryEngine        previously loved, not recent
  ColdStartLearningSystem       transparent cold-start candidates
  OfflineRecommendationEngine   downloaded-only candidates
  MusicSequencePredictionEngine learned transition likelihoods
  NegativeLearningSystem        reliable negative evidence
  RecommendationScoringEngine   feature vectors and scores
  RecommendationRankingEngine   C++ ranking kernel bridge
  RecommendationDiversityEngine artist/album/genre diversification
  RecommendationExplanationEngine grounded explanations
  RecommendationOrchestrator    the complete pipeline
  MusicRecommendationsSystem    per-consumer unified facade
  MusicRecommendationEngine     pluggable engine API

Learning loop
  ContinuousLearningSystem      event batching and scheduled training
  RecommendationFeedbackSystem  lifecycle and exposure tracking
  PersonalizationModelTrainer   feedback → pairwise examples
  IncrementalModelTrainer       pairwise logistic kernel bridge
  UserModelTrainer              per-user, sufficiency-gated training
  MusicModelTrainingSystem      training orchestration
  RecommendationModelRegistry  integrity-checked active models
  ModelVersioningSystem         version/compatibility descriptors

Operations
  RecommendationPersistenceSystem atomic, schema-versioned snapshots
  RecommendationCacheSystem       precisely invalidated bundles
  RecommendationPrivacySystem     local-only state and real deletion
  RecommendationDiagnosticsSystem operational measurements
  IndividualPersonalizationSystem per-user isolation
  PersonalizationAlgorithmEngine  content-based, clustering, bandit, Bayesian
  OnDeviceInferenceEngine         local model inference
  PredictiveRecommendationSystem  prefetched, invalidated predictions
  RecommendationEvaluationSystem  chronological holdout evaluation
  RecommendationMetricsSystem     precision/recall/NDCG/MRR/coverage
  RecommendationExperimentSystem  gated offline experiments
```

## How learning works

- Every interaction the app reports becomes a `ListeningEvent` with an
  explicit id; `ContinuousLearningSystem` gates every event through the
  bounded `ListeningEventStore` before any learner sees it, so one
  interaction is never learned twice (a replay is counted in the
  diagnostics, not learned). The recent-event window is persisted with
  the profile, so the duplicate guard survives a restart, and it is
  replayed into the guard without re-learning anything.
- `MusicBehaviorLearningSystem` converts events into reliable signals.
  Accidental skips (under 8 s / under 8 %), queue and automatic
  selections, and downloads (weight 0.3) do not become strong
  preferences. Only reliable negative signals train the negative learner.
- Every accepted event also feeds the `MusicRelationshipGraph` (real
  catalog relations plus within-session co-occurrence) and the
  `ListeningSessionTracker`; when a session closes (a new session id or
  a >20-minute gap), `UserMusicLearningSystem.consolidateSession`
  strengthens its artists — from sessions, never from one song.
- `UserMusicProfile` holds decayed affinity tables for tracks, artists,
  albums, genres, contexts and hours. Each observation decays the old
  value with a half-life (30 days by default), blends the new evidence
  with a rate that grows with existing confidence, and raises
  confidence asymptotically — a session cannot overwrite established
  taste, and a single skip cannot define a dislike.
- Context uses only music-related information the app reports (playback
  source and offline state); no location, contacts or health data.
- Temporal learning is per local hour; only recurring behaviour becomes
  a pattern with an explicit observation count and confidence.

## Recommendation pipeline

1. `RecommendationOrchestrator` loads the persisted profile, models and
   replay window once.
2. Retrieval is bounded and provider-driven (library, related items,
   searches, popular baseline, learned sequence successors and
   relationship-graph co-occurrence); no full-catalog scan.
3. Candidates are filtered by context (offline = downloaded only),
   explicit exclusions and reliable negative evidence.
4. Features are computed locally, scored by the trained model, ranked by
   the C++ kernel, then diversified. Seed similarity falls back from
   exact metadata keys and learned co-occurrence to deterministic
   feature-hashed embedding cosine (enriched by cached acoustic analysis
   of authorized local audio, never of streams). For the open-ended
   consumers the exploration rate comes from the learned discovery
   tolerance and the session-intent estimate.
5. Explanations come from the winning scoring signal; when no positive
   signal is strong enough there is no explanation.
6. Results are cached with profile revision, model version, context and
   catalog generation as the validity key; every result id is recorded so
   feedback and training can attribute outcomes.

## Training and evaluation

- Feedback is only recorded after a recommendation was displayed, so an
  item that was never shown is never treated as rejected.
- `PersonalizationModelTrainer` builds pairwise examples from positive
  and negative outcomes; `IncrementalModelTrainer` performs a bounded
  pairwise logistic step (`rk_train_step`) with L2 and cancellation.
- Models are only activated after integrity/compatibility checks; the
  previous version is retained for rollback. The training system accepts
  an optional activation gate (the host can install a holdout check);
  the default policy registers a pass only when the parameter change is
  meaningful.
- `RecommendationEvaluationSystem` splits feedback chronologically:
  earlier feedback trains, later feedback evaluates. Baselines are the
  untrained defaults, play-count, recency and a content-based ranker —
  none of them the live model. A change is only activated by
  `RecommendationExperimentSystem` when it improves at least one metric
  without regressing another.
- Baseline comparisons use the untrained defaults, play count and
  recency, never a fabricated benchmark.

## Persistence and privacy

- Persistent state: `Application Support/OpenTune/RecommendationKit`
  (profile + models + bounded recent-event replay window, atomic JSON,
  schema-versioned, additive decoding).
- Disposable caches: `Caches/OpenTune` (through the app's cache root).
- A corrupt snapshot is moved aside (`learning.unreadable.json`), never
  loaded as garbage.
- Every scope lives in its own `profiles/<scope>` directory; the active
  scope cannot escape it.
- Deleting learning removes the persisted state and the active scope's
  in-memory state; nothing is transmitted or analysed remotely.

## Using the package

```swift
import RecommendationKit

let system = MusicRecommendationsSystem.make(
    catalog: yourCatalogAdapter,          // your RecommendationCatalog
    storage: yourStorage,                 // your RecommendationStorageLocation
    scopeIdentifier: "local"
)
await system.start()

// Forward real listening events.
await system.handle(event)

// Ask for recommendations for one existing consumer.
let bundle = await system.recommend(
    consumer: .home,
    context: RecommendationContextSnapshot(source: .library),
    seed: currentItem
)

// Report what happened to a recommendation the UI displayed.
await system.recordFeedback(feedback)
```

The app does this in `OpenTune/Intelligence/UserMusicRecommendationManager.swift`.

## Verifying

```sh
cd OpenTune/RecommendationKit
swift build
swift test
```
