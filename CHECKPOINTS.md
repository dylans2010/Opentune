# OpenTune — Checkpoints (Design Refinement, Playback, Discovery Update)

Updated: 2026-12-01
Branch: main — earlier uncommitted Phase 3 work recovered and kept; no reset/stash.

Status legend: COMPLETE & VERIFIED / IMPLEMENTED BUT UNVERIFIED / IN PROGRESS / PENDING / BLOCKED.

## Phase 1–2 — COMPLETE & VERIFIED (recovered, untouched)
Apple Music-inspired Now Playing + Lyrics, immersive artist scrolling, For You Right Now cards,
compact Frequently Accessed cards, short section titles, compact DJ in Now Playing, Liquid Glass
Library chips, native TabView + Mini Player, symbol Lyrics/AirPlay controls.

## Phase 3 — COMPLETE & VERIFIED (source, build, unit tests); runtime listening check outstanding

### Transition Studio / playback — COMPLETE & VERIFIED (build/tests); audible check outstanding
- AudioEnginePlayer stops and resets before graph mutation, retries engine start.
- Transition reserve/lead time, analysis-driven rebuild, incoming buffering wait, gain matching from
  the analysis store, two-player stream preview (TransitionPreviewPlayer), previews.
- Fixed this session: StreamResourceLoader was private, blocking TransitionPreviewPlayer.
- Fixed this session: SectionTitle call sites passing nil for a non-optional strapline.

### Instant lyric translations — COMPLETE & VERIFIED (tests)
- In-flight dedupe, cache survives lyrics-cache eviction and relaunch (new test), same-language skip,
  per-line dedupe, Foundation Models session reuse, startup preparation via
  GlobalCacheManager.scheduleTranslationPreparation.

### Motion Artwork — COMPLETE & VERIFIED (source + policy tests)
- Presenter lifecycle on cover/uncover, Reduce Motion / Low Power / memory pressure handled.
- Used on Home (PredictiveHomeViews), Now Playing, artist/album/playlist pages.

### Sing — COMPLETE & VERIFIED (build + separation tests); on-device timing outstanding
- Stride-safe MLMultiArray input/output indexing (validated layouts + bounds), engine stop/reset
  before graph mutation, debounced UserDefaults writes, single @Published write path, bounded
  translation/separation tasks, separation cache.
- NEW this session: proactive Sing preparation + Player wiring.
  - Prepares the current downloaded track, up to 12 upcoming songs, favourites, downloads,
    frequently played library songs; 24 candidates maximum, serialised (concurrency 1), only when
    a separation model is already installed. Never downloads a model on its own.
  - Yields to playback, Low Power Mode and thermal pressure through BackgroundWorkCoordinator.
  - Cached stems auto-activate only after the user enabled separated vocals (sing.userEnabled);
    otherwise Sing shows "ready". A readiness notification activates the current track as soon as
    a background pass commits, without waiting for the next song.
  - Joins an in-flight background separation instead of cancelling/restarting it when the user
    opens Sing for the same track and model.
  - Toggles: "Prepare songs automatically", "Prepare upcoming songs", "Offline preparation".
  - Persistent cache now lives under Caches/OpenTune/Sing (GlobalCacheManager participant),
    with LRU limits (2 GB / 200 entries) and source-hash + model + pipeline validation.

## Phase 4 — IMPLEMENTED & VERIFIED (build + Core tests); live-network and UI smoke checks in progress

### OCUserMusicChoices — COMPLETE & VERIFIED (11 tests)
- Core: Sources/OpenTuneCore/Intelligence/UserMusicChoices.swift
  - UserMusicChoiceKind / Layout / Section / Snapshot (additive decoding).
  - UserMusicChoicesEngine: deterministic rows from library, play/skip history, Music Memory,
    search history and catalog candidates only. No network, no invented tracks, no fabricated
    "mood" labels; time-aware rows appear only when the matching history exists.
  - Cross-process determinism: every comparator has a full tie-break, and the Daily Mix source
    comparator in RecommendationEngine was given a stable final key (equal scores previously
    reordered randomly on each launch).
  - UserMusicChoicesCache (FeatureCacheParticipant, Caches/OpenTune/UserMusicChoices, 24 h).
  - UserMusicChoicesNarrator: optional on-device subtitle, always grounded in real songs; keeps the
    deterministic subtitle when the model is unavailable or fails.
- App: Intelligence/UserMusicChoicesCoordinator.swift loads the cached snapshot, regenerates off the
  main actor, republishes to Search. Search empty-query state renders the rows (hero/shelf cards,
  See All into the existing track collection sheet). Hidden when personalization is paused.
- Tests: Tests/OpenTuneCoreTests/UserMusicChoicesTests.swift (grounding, dedupe, determinism,
  signature, time windows, disliked filtering, additive decode, cache TTL).

### Internet Radio — IMPLEMENTED & VERIFIED (build + 11 Core tests); live playback unverified
- Core (Sources/OpenTuneCore/Radio/): RadioModels, RadioBrowserClient, RadioCache, RadioService,
  RadioFavoritesStore. Real Radio Browser endpoints only, defensive decoding (numbers sent as
  strings, countrycode alias), size caps, host fallback, stream probe by headers.
  Discovery = topclick + top tags; failing genres are skipped, never replaced with fake stations.
- App: Radio/RadioPlaybackManager.swift
  - Live streams get a dedicated AVPlayer (no fake duration/seek), real buffering and failure state,
    Live badge in Now Playing, artwork from the station favicon.
  - AVAudioSession .playback/.longFormAudio, interruption and route-change handling; background
    audio mode already present in project.yml.
  - Lock Screen / remote commands stay owned by Player, which forwards play/pause/toggle while radio
    is active and reports next/previous/seek as noSuchContent for a live stream.
  - Starting a song stops the station; starting a station pauses the song.
- App: Radio/RadioViews.swift — RadioBrowseView (favorites, recents, popular, genres, search) and
  RadioNowPlayingView (play/pause, favorite, station site, "More like this" from a real tag).
- Entry point: Search browse state has a Radio card; Route.radio / Route.radioStation registered once
  in RoutedStack (and the Player route sheet).

### Search redesign — PARTIALLY IMPLEMENTED, deliberate deviation
- Recent searches already existed in SearchView and were verified: tap to search, per-row remove,
  Clear all, persisted through LibraryStore.searches. No duplicate storage was added.
- Dynamic OCUserMusicChoices rows now occupy the empty-query state.
- Deliberate deviation from the original brief: Search keeps its own field and does not adopt
  .searchable. AGENTS.md requires SearchView to draw its own field so it can always be left, and
  that is what the current implementation does. RadioBrowseView (a pushed page) does use .searchable.
  Flagged here rather than silently regressing the documented navigation behaviour.

## Phase 5 — COMPLETE & VERIFIED for build/install; runtime UI smoke check outstanding
- Core: swift build PASS, swift test PASS 233 tests / 13 suites (includes new Radio and
  UserMusicChoices suites).
- iOS Simulator arm64 build PASS, no warnings.
- iOS Release device build PASS (signed, automatic signing), installed and launched on the physical
  iPhone 17 (Dylan's iPhone, UDID 00008150-001A39AE2293401C) via devicectl. Launch succeeded.
- macOS Release build PASS (signed with Apple Development: dylansoriq@gmail.com, team 3Z586KMX37),
  deployed to /Applications/OpenTune.app, codesign --verify --deep --strict PASS, launched and still
  running. User data in ~/Library/Application Support/OpenTune left untouched.
- Feature caches registered at launch: UserMusicChoicesCache and RadioService added to
  GlobalCacheManager via IntelligenceBootstrap.start.
- Outstanding: no manual runtime pass of the new Radio playback, OCUserMusicChoices rows or Sing
  auto-prepare on the device was performed in this session; only build, install and launch are verified.
- Commit + push: this commit.

## Phase 6 — DJ 2.0, immersive playback, Sing and radio hardening — IN PROGRESS (build/tests; runtime pending)

### DJ 2.0 — IMPLEMENTED, build/tests; runtime session audit pending
- Core: Intelligence/DJListening.swift and DJEngine.swift now carry 13 modes (For You, Discover,
  Favorites, Rediscover, Mix, Mood, Similar, Energy, Chill, Focus, Throwback, Surprise, Custom),
  persisted preferences and feedback, context/similarity/discovery/confidence signals, energy
  trajectory, artist and genre diversity, fatigue avoidance, skip recovery, mode-aware planning
  and deterministic fallback. Natural-language instructions resolve against the real catalogue;
  no titles/artists/IDs are invented. Apple Foundation Models are optional and only shape queries.
- Each DJPick now carries an additive, bounded confidence estimate derived from real signals
  (known track, play count, analysis, mood match, ranking score and feedback) and never affects
  queue order. Older stored picks decode with the neutral default. The explanation names a strong
  match or exploratory pick only at honest thresholds.
- Session: DJSession.swift preserves manual queue entries, mutates only automatic picks, replenishes
  automatically, validates the queue, records feedback and can save a session. Starting a station
  stops an already-running DJ session (observed from the real radio state), and starting DJ while a
  station is live is refused; neither path can replace the other's audio.
- UI: Views/Intelligence/DJView.swift ordered Session → Personalization → Instructions → Upcoming
  → Feedback → Session actions. The session actions card shows a persisted feedback summary
  (liked / less like this / rejected / avoided artists) and a truthful "Reset DJ Feedback" action.
  DJControlSheet uses .sheet and .presentationDetents([.medium]) exclusively, with internal scrolling.
- Now Playing: dedicated Views/Player/DJNowPlayingInterface.swift overlay-only animated perimeter,
  artwork-derived palette, activation/updating/deactivation states from the real DJSession, no hit
  testing or layout changes, gated for Reduce Motion / Low Power / thermal / memory / background.
  DJ symbol toggles or opens configuration; a small slider.horizontal.3 settings button appears
  only while DJ is active.

### Now Playing / Lyrics / Sing — IMPLEMENTED, build; visual runtime pass pending
- Now Playing: Apple Music proportions, smaller corner container, dominant primary controls,
  secondary controls reduced, explicit badge, elapsed/remaining progress, lyrics preview, AirPlay,
  Queue, DJ and conditional DJ Settings. The oversized filled play circle was removed; the primary
  transport is now a large plain symbol. Queue stays reachable without restoring a permanent
  segmented control.
- Lyrics: large bold active line, inactive line fading/scale, immersive artwork backdrop, masked
  scroll edges, tap-to-seek, instrumental-break rows. Progressive word highlighting uses real
  provider timestamps and a clipping mask (per-word fill from startMs/endMs); lines without verified
  word timings never claim word sync. Translated text sits below the original, and a compact
  "Lyrics from <provider>" credit remains on the lyric surface.
- Sing: compact microphone activation and compact native vocal slider; no full-screen preparation
  or oversized Separate Vocals button. Sing settings are a native Form with Sing, Automatic
  Preparation, Default Vocal Level, Prepare Upcoming Songs, Offline Preparation, Cache Storage and
  Clear Sing Cache; diagnostics sit in Advanced.

### Internet Radio — HARDENED, source-audited; live runtime verification BLOCKED
- Root-cause audit: remote-command handlers read RadioPlaybackManager.shared.isActive from
  MediaPlayer callbacks that can run off the main actor. The previous unconditional
  MainActor.assumeIsolated would trap (Swift 6 actor-isolation crash) in exactly that case. The
  handlers now branch on Thread.isMainThread: synchronous work on main, a MainActor task otherwise;
  next/previous/seek fail safely off-main instead of trapping. Library-to-radio handoff now stops
  the AVAudioEngine path, pauses the library player and marks it radio-suspended even on the
  AVPlayer path, so a later play cannot run a song under a live stream.
- RadioPlaybackManager validates HTTP(S)/host, activates the audio session before av.play(), tears
  down old KVO/notification tokens, handles item failure/stall/interruption/route loss, rebuilds a
  failed item on resume, restarts finite streams at zero, and no longer leaks the previous song's
  artwork into the station's Now Playing metadata.
- RadioNowPlayingView rebuilt as a live-stream screen: artwork, LIVE badge, station metadata,
  favorite/play/AirPlay, retry, codec/bitrate/country chips, related stations and a live-stream
  note. No seek bar, duration or track list. Related-station loading is race-safe.
- No crash report was found in ~/Library/Logs/DiagnosticReports and no iOS simulator/runtime is
  currently available. Live playback, redirects, interruption recovery and invalid-stream handling
  are NOT runtime-verified and must not be reported as such.

### Verification status
- Core: `swift build && swift test` PASS — 240 tests / 13 suites, including all-13-DJ-modes,
  tempo-compatible sequencing, confidence bounds and legacy DJPick decoding.
- OpenShareSDK: `swift build && swift test` PASS — 52 tests / 5 suites.
- iOS Simulator arm64: BUILD SUCCEEDED, 0 warnings.
- macOS OpenTuneMac: BUILD SUCCEEDED; only the existing AppIntents metadata-skip warning
  (no AppIntents.framework dependency).
- Runtime playback, live radio, audible Sing separation and on-device visual checks remain
  unverified; no installed iOS Simulator runtime and no crash report were available in this
  environment.

## Verification commands
- Core: cd OpenTune/OpenTuneCore && swift build && swift test
- App: cd OpenTune && xcodegen generate && xcodebuild -project OpenTune.xcodeproj -scheme OpenTune
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO
  ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO

## RecommendationKit (2026-12-03)

- New independent local package `OpenTune/RecommendationKit` (Swift 6): Swift public API,
  C11 kernels (`RecommendationNative`), C++17 kernels (`RecommendationRankingCXX`), Swift package
  tests. It imports neither `OpenTuneCore` nor any app target; `project.yml` adds the package and one
  app dependency.
- Subsystems implemented with real logic: listening events (duplicate-safe), sessions, behaviour
  signals, user learning, profile with decayed affinities, preference/patterns, intent, context/temporal,
  track/artist/album/genre intelligence, feature extraction, audio analysis, deterministic embeddings,
  similarity, relationship graph, candidate retrieval, discovery/rediscovery/cold start/offline,
  sequence prediction, negative learning, scoring/ranking/diversity, explanations, feedback,
  trainers, model registry/versioning, persistence, cache, privacy, diagnostics, algorithms,
  on-device inference, predictions, evaluation/metrics/experiments, per-consumer facade,
  orchestrator.
- Integration: `OpenTune/Intelligence/UserMusicRecommendationManager.swift` is the only boundary
  (catalog provider adapter + storage location + event forwarding + typed result resolution).
  `RecommendationsCoordinator.start(library:)` starts it; the legacy stack still runs until each
  consumer is verified on the package (documented in `RecommendationKit/Documentation/MigrationInventory.md`).
- Verification: package `swift build` PASS; `swift test` PASS 24 tests / 0 failures (after fixing
  three real learning bugs: completed plays not counted, unreliable signals applied, duplicate events
  not rejected).
- App build (2026-12-03, follow-up): **BUILD SUCCEEDED**, 0 warnings, arm64 simulator, no signing.
  The pre-existing compile failures were repaired (they blocked every build):
  `x ?? await y` hoisted in `DJContextEngine`, `HistoryTasteEngine`, `MoodGenreEngine`,
  `NativeTasteEngine`; `DJVoiceScriptGenerator` now calls `DJVoiceLanguageTemplates.formatted`;
  `DJVoiceProfile`/`DJVoiceProcessingConfig` are `Hashable`; `AppleSpeechVoiceEngine` uses
  `AVSpeechSynthesisVoiceQuality`, a `@preconcurrency` delegate, a main-actor renderer with a
  Sendable result box; `KokoroVoiceEngine` no longer holds `NSLock` across awaits;
  `DJVoiceAudioProcessor` uses Apple's Dynamics Processor component (`AudioToolbox` params,
  headroom derived from the compression ratio) and ends on `insufficientDataFromInputNode`;
  DJ voice views use the SDK 27 `Section`/`preview(text:)` APIs (a small `SectionCompat`
  shim restores title+footer `Section`), `ForEach` ids, formatted interpolations, and the
  profiles list body is split into `profileRow` + presentation bindings; `DJVoicePlaybackCoordinator`
  parses notification values before hopping to the main actor. The coordinator now starts
  `UserMusicRecommendationManager.shared.start(library:)`.
- Verification after the repair: app **BUILD SUCCEEDED** zero warnings; OpenTuneCore
  `swift build` + `swift test` PASS (363 tests / 15 suites); RecommendationKit
  `swift build` + `swift test` PASS (24 tests). Test-only compile breakage was repaired
  too (`throws` on throwing `@Test` functions, `try #require` optional unwraps, argument order).
  One real planner bug surfaced by a test: phrase alignment was abandoned entirely whenever the
  aligned shift would end past the track; `nearestPhraseBeat` is now shift-range-aware so it picks
  the nearest phrase beat that fits. No UI redesign or playback behavior change beyond that fix.
- Legacy wiring for the package still needs persisted-state migration; no legacy recommendation
  data is rewritten yet.
