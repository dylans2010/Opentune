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
    MIPersonalization.c      per-listener taste vector, contextual bandit,
                             decaying sequence model, Wilson facet profile,
                             score calibration, rank fusion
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

## Per-listener models (C)

`MIPersonalization.c` holds the models that make a recommendation specific to one
listener. They are plain C behind opaque handles, so Swift only sees the ABI.

| Model | What it learns | Where it is used |
| --- | --- | --- |
| `mi_taste` | A latent taste vector over the local metadata embedding, updated with online logistic regression from this device's rewards. | `taste` score term in ranking. |
| `mi_bandit` | One diagonal-ridge weight vector per candidate source, with an optimistic upper bound. | Bounded ±0.08 exploration bonus. |
| `mi_seq` | Time-decayed track-to-track hand-overs with a per-source total. | `ListeningPatternEngine`, next-track prediction. |
| `mi_profile` | Facet counters (artist, genre, era, energy, tempo, valence, album, duration) with a Wilson lower bound. | `profile` score term, so thin evidence cannot outrank deep evidence. |
| `mi_cal` | Binned mapping from model score to the reward the listener actually gave. | Final score calibration. |
| `mi_rrf_fuse` | Reciprocal rank fusion of several local ranked lists. | `RankFusionEngine`. |

Every model is bounded, decays with time and is saved inside the encrypted
`model.bin` snapshot. `clear(.all)` resets all of them.

A strong session anchor (Search, Siri, a manual pick) scales the taste, profile
and bandit terms down for **every** candidate, so an explicit choice is never
overruled by history.

## Ranking signals

- **Exposure fatigue.** The exposure ledger already records what was shown. An
  item shown but never picked loses up to 0.28 of score, and an unpicked item
  shown again within 20 hours loses a little more. The penalty decays, so one
  later pick restores the item.
- **Exploration slots.** `MIRequest.explorationBudget` (default 0.15) reserves
  the tail of the list for items with no play history, so the model keeps
  learning instead of closing in on the same songs.
- **Objective diversity.** The MMR lambda is per objective: `.discover`,
  `.surprise` and `.hiddenGems` get variety; `.energy`, `.chill`, `.focus`,
  `.lateNight` and `.morning` stay coherent; the rest sit in between.
- **Album cap.** One album cannot fill the list once the pool has 6+ albums.
- **DJ memory.** `rankDJ` filters through `DJSessionMemoryEngine`, so a session
  never repeats a song while the pool has alternatives.
- **Evaluation.** `evaluate(sampleLimit:k:)` ranks the listener's own completed
  plays and likes again and reports precision@K, MRR and NDCG@K against a
  popularity baseline. It is in-sample, so use it to catch regressions, not to
  promise future quality.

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
| Personalisation (C) | `TasteVectorEngine`, `ContextualBanditEngine`, `SequenceModelEngine`, `FacetProfileEngine`, `ScoreCalibrationEngine`, `RankFusionEngine` |
| Quality | `ExposureIntelligenceEngine`, `MIEvaluationReport` |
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
