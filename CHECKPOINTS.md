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
- NEW this session: SingPreparationCoordinator + Player wiring.
  - Prepares the current downloaded track and up to two upcoming ones, serialised, only when a
    separation model is already installed, never downloading a model on its own.
  - Yields to playback, Low Power Mode and thermal pressure through BackgroundWorkCoordinator.
  - Never turns Sing on by itself: cached stems only auto-activate after the user has enabled
    separated vocals (sing.userEnabled); otherwise Sing shows "ready".
  - Toggle "Prepare songs automatically" in Sing settings (sing.autoPrepare, default on).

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

## Verification commands
- Core: cd OpenTune/OpenTuneCore && swift build && swift test
- App: cd OpenTune && xcodegen generate && xcodebuild -project OpenTune.xcodeproj -scheme OpenTune
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO
  ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO
