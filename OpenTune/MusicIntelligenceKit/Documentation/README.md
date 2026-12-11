# MusicIntelligenceKit

Shared, on-device music intelligence for Listenify: behavioural events, preference
models, retrieval, ranking, search personalisation and DJ steering.

**It has no network code.** Nothing here opens a socket, reads a URL or imports a
cloud SDK. `PrivacyAuditTests.testSourcesContainNoNetworkingOrCloudAPI` scans the
sources on disk and fails if that changes.

## Layout

```
Sources/
  MusicIntelligenceCXX/      C kernels + C++ engines behind one C ABI
    include/.../MICore.h     the stable header Swift imports
    MIKernels.c              decay, EWMA, BM25, cosine, Beta sampling, drift
    MICore.cpp               preference tables, ANN index, MMR, Markov,
                             random-walk ranking, feature hashing, Thompson
                             sampling, online logistic regression
  MusicIntelligencePlatform/ Objective-C++ glue: file protection, backup
                             exclusion, device-only Keychain key
  MusicIntelligenceKit/      Swift actors, engines and storage
    Core/                    event schema, models, redaction
    Storage/                 SQLite store, encryption, retention
    Engines/                 preference, context, session, graph, embedding,
                             candidate, ranking, diversity, DJ, support
    Privacy/                 policy engine
    Metal/                   optional GPU cosine scorer (see benchmarks)
Tests/                       behaviour, benchmarks, privacy audit
```

## Where the data goes

* `Application Support/OpenTune/MusicIntelligence/intelligence.sqlite` — events,
  preference rows, graph edges, exposure ledger, counters. WAL, `secure_delete`,
  file protection, backup excluded.
* `.../model.bin` — the learned model snapshot, sealed with AES-GCM using a
  256-bit Keychain key (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`,
  `kSecAttrSynchronizable = false`). Outside tests the Keychain is the only key
  source; tests use a 0600 key file so `swift test` never prompts.

Retention prunes raw events after the policy's window and enforces an event cap.
Deleting intelligence removes rows, snapshots and caches; nothing is rebuilt from
retained records.

## Engines

| Area | Types |
| --- | --- |
| Behaviour | `BehavioralEvent`, `MIRedaction`, `FeedbackLearningEngine`, `MicroInteractionEngine` (exposure ledger in storage) |
| Preference | `UserPreferenceEngine`, `LongTermLearningEngine`, `ShortTermLearningEngine`, `OnlineLearningEngine`, `PreferenceEvolutionEngine`, `PreferenceConfidenceEngine` |
| Context | `ContextIntelligenceEngine`, `TemporalIntelligenceEngine`, `HabitRecognitionEngine` |
| Session | `SessionIntelligenceEngine`, `ListeningPatternEngine`, `PredictiveListeningEngine` |
| Memory | `MusicMemoryEngine`, `DiscoveryIntelligenceEngine` |
| Graph | `MusicRelationshipGraphEngine`, `ArtistRelationshipEngine`, `GenreRelationshipEngine`, `UserInterestGraphEngine` |
| Retrieval | `MusicEmbeddingEngine`, `AudioSimilarityEngine`, `VectorSearchEngine`, `CandidateGenerationEngine` |
| Ranking | `RankingIntelligenceEngine`, `RecommendationDiversityEngine`, `ExplorationExploitationEngine`, `NegativeFeedbackEngine`, `ColdStartIntelligenceEngine` |
| Language | `IntentPredictionEngine`, `MINaturalLanguageIntent` |
| DJ | `DJModeProfile`, `DJIntentEngine`, `DJEnergyProgressionEngine`, `DJSessionMemoryEngine`, `DJRecoveryEngine`, `DJNarrativeEngine` |
| Support | `LocalStorageEngine`, `IntelligencePrivacyEngine`, `IntelligencePerformanceEngine`, `IntelligenceDiagnosticsEngine`, `IntelligenceMigrationEngine`, `IntelligenceRecoveryEngine` |

## Algorithms

* Beta-smoothed preference estimate with a neutral prior whose mass fades with
  confidence, exponential decay per horizon (36 h short, 120 d long).
* BM25, cosine, feature-hash embeddings (FNV-1a, 96 dims, versioned).
* Random-hyperplane ANN with exact rerank and a bounded full-scan fallback.
* Personalised random walk with restart over the relationship graph.
* MMR diversity, Markov next-track prediction, Thompson sampling per source,
  online logistic regression over twelve ranking features, standardised drift.

Audio similarity uses only real analysed features (tempo, energy, loudness).
Missing features stay `nil`; nothing is invented.

## Search behaviour

`MusicIntelligence.searchBoosts(for:)` returns a value in [-1, 1] per song. The app
pushes it into `SearchExternalAffinity`, and `SearchPersonalizationEngine` adds it
with a 0.18 weight inside the existing relevance tier. Exact matches keep their
tier, so `21 Savage` still returns the artist first.

## Measured results (Apple silicon, macOS 27.3, Swift 6.4, Release)

| Workload | Result |
| --- | --- |
| Rank from 2,000 items, 250-event history | 55.8 ms average |
| 2,000 metadata embeddings | 25.1 ms |
| 10,000 cosine pairs (96 dims) | 0.85 ms |
| C cosine, 32,768 × 96 | 2.43 ms |
| Metal cosine, 32,768 × 96 | 3.07 ms |
| Flush (model + graph + counters) | 19.7 ms |

The CPU beats Metal at every size measured for 96-dimensional vectors, so the
pipeline uses the CPU. `VectorScoringMetal` stays available and tested for future
wide-vector workloads; it refuses batches below 16,384 rows.

## Known limits

* The SQLite file itself is protected and backup-excluded but not page-encrypted;
  only the learned model snapshot is sealed. Full-database encryption needs
  SQLCipher, which is not in the dependency set.
* The metadata embedding is a hashed bag of facets, not a trained neural
  representation. It is deterministic and versioned, and is not called semantic.
* RecommendationKit and SearchKit keep their own mature pipelines; this kit feeds
  them (search affinity, session anchor, DJ ranking) rather than replacing them.
