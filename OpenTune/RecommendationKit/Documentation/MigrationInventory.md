# Recommendation migration inventory

Audit of the recommendation-related code found in the repository at the
time `RecommendationKit` was introduced.

Status meanings:

- **Migrated**: equivalent behaviour exists in `RecommendationKit`.
- **Adapter**: remains in Listenify as a thin adapter to the package.
- **Planned**: still lives in `OpenTuneCore` / app code; not yet moved.
- **Removed**: verified migration, original deleted (none yet).
- **Legacy**: superseded but still started by `RecommendationsCoordinator`.

## `OpenTuneCore/Sources/OpenTuneCore/Recommendations`

| Component | Responsibility | Package destination | Status |
| --- | --- | --- | --- |
| `RecommendationEngine.swift` | Taste profile from history, Quick Picks, mixes, discovery | `MusicFeatureExtractionEngine`, `RecommendationOrchestrator` | Planned |
| `RecommendationEngine` + `QueueBuilder` | Mix assembly from seeds | `MusicRecommendationsSystem` (`.mixes`) | Planned |
| `DJVoice` engines (`DJVoiceScriptGenerator`, `DJVoiceLocalizedTemplates`, `DJVoiceContextEngine`) | DJ commentary scripts | out of scope (not recommendation) | Legacy |
| `Recommendations/DJContextEngine.swift` | DJ next-track context | `ContextualIntelligenceSystem` | Planned (app build broken before migration) |
| `Recommendations/HistoryTasteEngine.swift` | History taste weighting | `MusicPreferenceEngine` | Planned |
| `Recommendations/MoodGenreEngine.swift` | Mood stations + genre affinity | `MusicRediscoveryEngine`, genre tables | Planned |
| `Recommendations/NativeTasteEngine.swift` | Native taste scoring | `RecommendationNative` kernels | Planned |
| `RecommendationsCoordinator.swift` | Fan-out to all consumers | `UserMusicRecommendationManager` (adapter) | Adapter |
| `MusicMemory`, `MusicMemoryStore` | Learned preferences snapshot | `UserMusicProfile` | Adapter (read through `MusicMemoryManager.snapshot`) |
| `Library Intelligence` | Library prompts / filters | `RecommendationCatalog` provider | Adapter |
| `Recommendations/OCUserMusicChoices` bridge | Explicit user choices | `ListeningEvent` forwarding | Planned |

## `RecommendationsCoordinator` consumers

| Consumer | Current implementation | Status |
| --- | --- | --- |
| Home / For You Right Now / Quick Picks | `RecommendationsCoordinator` pulls from `RecommendationEngine` | Legacy (still served by old engine) |
| DJ / Intelligent Shuffle | `IntelligenceBootstrap` → `IntelligentShuffle` | Legacy |
| Rediscover / Mood Stations | `MoodGenreEngine` | Legacy |
| Discover / Search quick picks | `RecommendationEngine` | Legacy |
| Playlist generation | `PlaylistGenerator` (Core) | Legacy (not recommendation-owned) |
| Intelligent Downloads / Offline Mix | `IntelligentDownloadPlanner`, `OfflineMixGenerator` | Legacy (availability only) |
| Listening statistics | `ListeningStatisticsStore` | Legacy (feeds asynchronously) |

## Application integration

| File | Role | Status |
| --- | --- | --- |
| `OpenTune/Intelligence/UserMusicRecommendationManager.swift` | The only RecommendationKit boundary; catalog adapter, storage location, event forwarding, typed results | Adapter (new) |
| `OpenTune/Intelligence/RecommendationsCoordinator.swift` | Starts the manager; old stack still runs | Adapter + legacy |
| `project.yml` | Adds the local package and its app dependency | Adapter |

## Package internals

`RecommendationKit` implements the subsystem inventory (listening events,
learning, profile, preference, patterns, content intelligence, candidate
retrieval, scoring, ranking, diversity, discovery, rediscovery, sequence
prediction, cold start, offline, negative learning, explanations,
orchestration, persistence, cache, privacy, diagnostics, training, model
registry/versioning, evaluation, metrics, experimentation, embeddings,
similarity, relationship graph, feedback, inference, predictions and the
per-consumer facade) in its own directory-per-subsystem layout, with C and
C++ kernels built as separate targets.

## Not yet migrated

- Consumers still call the legacy `RecommendationsCoordinator` stack; the
  new system is started alongside it so both can be compared, not as a
  permanent duplicate.
- No persisted legacy recommendation data is rewritten; the package starts
  its own profile and only learns from interactions that happen after it is
  started.
- The full migration of the consumers above is blocked by the app target's
  pre-existing compile failures outside this task (see CHECKPOINTS.md).
