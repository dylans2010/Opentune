# Listenify — contributor notes

- iOS app (SwiftUI) in `OpenTune/OpenTune`, widget extension in `OpenTune/OpenTuneWidgets`,
  code shared by both in `OpenTune/Shared`, Foundation-only core package in `OpenTune/OpenTuneCore`.
- XcodeGen source of truth is `OpenTune/project.yml`; the generated `OpenTune/OpenTune.xcodeproj`
  and generated app/share `Info.plist` files are tracked for device-signing builds. Run
  `cd OpenTune && xcodegen generate`
  after adding or removing files, review generated metadata, and keep `xcuserdata` out of commits.
- Swift 6 language mode everywhere; keep the build free of warnings.

## Listenify identity and legacy identifiers

- The product is **Listenify** ("Music. Without limits."). User-facing text uses the name directly; shared values live in
  `Branding` (`OpenTuneCore/Branding.swift`: name, tagline, feature brands such as Listenify Connect / DJ / Rewind /
  Optimized / Audio Experience). Standalone feature names (Smart Shuffle, Open Share, Music Memory…) stay unprefixed.
- Device synchronization is presented as **Listenify Connect** on iOS and macOS.
- `CFBundleDisplayName`/`CFBundleName` are Listenify; the share extension is "Transfer to Listenify". Feature flags are
  `com.Listenify.<Feature>.isEnabled` (bundled plist only, never persisted, so renaming them is safe).
- Retained on purpose — never rename without a planned migration (centralised in `LegacyIdentity`):
  - Bundle IDs `com.opentune.ios` / `com.opentune.mac`, App Group `group.com.opentune.ios`, keychain items and
    `X-OpenTunes-*` headers: update continuity, sandbox containers, keychain sessions and backend contracts.
  - Storage folders `Application Support/OpenTune` and `Caches/OpenTune` (every package and app path): imported tracks
    store absolute artwork file URLs containing the folder name, so moving it would orphan user data. Nothing is moved,
    so no data migration is needed.
  - UserDefaults keys (e.g. `com.OpenTune.SonicKit.OnboardingSound.isEnabled`, `account.activeOpenTunesUserID`) and the
    `openTunesUserID` Firestore/Codable field names.
  - `opentune://` URL scheme (Auth0 callbacks and Spotify redirect are registered against it; `listenify://` is accepted
    too via `SocialDeepLinkParser.alternateCustomSchemes`), universal-link host `opentune.app`, Bonjour services
    `_opentune-sync._tcp` / `_opentune-drop._tcp`, pairing salts `OpenTune-Pairing-v2` / `OpenTune-Sync-v2`.
  - Firebase project `opentune-social-app`, Auth0 tenant `opentunes.us.auth0.com`, exchange endpoint
    `opentune-auth0-exchange.vercel.app`, background task identifiers `com.opentune.*`.
  - Module, target, scheme, directory and type names (`OpenTuneCore`, `OpenTunesCloudKit`, `OpenTune` target,
    `OpenTune.xcodeproj`, `OpenTune*` types): internal only, never user-visible and not persisted.
  - DJ voice profiles export as `listenify.djvoice.profile` and still import `opentune.djvoice.profile`.
  - Historical records: `CHECKPOINTS.md`, tracked build logs, the vendored GlassIntroKit `NOTICE`.
- External follow-ups needing console access (not done in code): App Store Connect name/metadata, an Auth0 callback for
  `listenify://` if it should become primary, an `apple-app-site-association` on a Listenify domain, and copy in deployed
  Cloud Functions notifications.

## Verify

- Core package build + tests (macOS): `cd OpenTune/OpenTuneCore && swift build && swift test`
- OpenShareSDK build + tests (macOS): `cd OpenTune/OpenShareSDK && swift build && swift test`
- SonicKit build + tests (macOS, ~40 s): `cd OpenTune/SonicKit && swift build && swift test`
- GlassIntroKit build + tests (macOS; the suite takes about 15 minutes): `cd OpenTune/GlassIntroKit && swift build && swift test`
- App + widgets + share extension (no signing; arm64 only keeps disk use down):
  `cd OpenTune && xcodegen generate && xcodebuild -project OpenTune.xcodeproj -scheme OpenTune -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO`
- Comment/test cleanup script: `./cleanup_tests_and_comments.sh` (`--dry-run`, `--tests-only`, `--comments-only`).

## Rules

- No fabricated content: widget previews use redacted placeholders; mixes, stats and
  collections come only from real listening data.
- Never report audio processing (EQ, ReplayGain boost, gapless) as active unless that
  pipeline is really processing the current track.
- Persisted models only change additively (`decodeIfPresent`) so existing libraries keep loading.

## Navigation

- Every pushed page is value-based and registered once, at the root of `RoutedStack` (`Components.swift`):
  `Route`, `SettingsDestination`, `LibraryDestination`. Push with `NavigationLink(value:)` or the
  environment actions `\.openRoute`, `\.openSettings`, `\.openLibraryDestination`.
- Never push with `NavigationLink(destination:)` inside a `RoutedStack`, never declare
  `navigationDestination` inside a pushed view, and never put a `NavigationLink` in a `Menu` —
  that combination is what made every Settings section dead.
- Primary navigation is a genuine native `TabView` (`RootView`, one `Tab` per destination, `.tabViewStyle(.sidebarAdaptable)`, `.tabBarMinimizeBehavior(.onScrollDown)`, `.tint(AppTheme.accent)`). The three primary destinations are Home, Search and Library; Recently Played, Downloads, Statistics and Settings are hidden from the tab bar (`.defaultVisibility(.hidden, for: .tabBar)`) and live in the "Your Music" sidebar section on regular size class. Each tab keeps its own `RoutedStack`, so navigation history and scroll position survive switching. The Mini Player sits in `.tabViewBottomAccessory`. The old custom Liquid Glass capsule + separate circular Library control are gone — do not reintroduce them. Discover no longer exists as a destination — its content (DJ, Ask for Music, Mood Stations, mixes, Rediscover, Smart Collections, Offline Mix) lives in SearchView's empty-query browse state. Search focus is driven by a focus token (`focusSearch()`, via Cmd-F / `.openTuneFocusSearch` / deep links), not a cover. `SearchView`
  draws its own search field, keyboard-dismiss and close buttons (no `.searchable`), so it can always be left.
- The Library search field uses `.navigationBarDrawer(displayMode: .always)` and is never applied conditionally.
- The system top scroll edge blur is off app-wide: `.openTuneScrollEdgeEffects()` (`DesignSystem/ScrollEdgeEffects.swift`)
  is applied once at `RoutedStack`, `RootView` and `PlayerView`, and SwiftUI carries it to descendant `List`/`ScrollView`/`Form`
  containers and to sheets and covers presented from those roots. A new scrolling screen inside a `RoutedStack` needs nothing;
  a screen presented in its own window or UIKit host applies the modifier to its scrolling container. Bottom edge effects are
  left to the system.
- Now Playing is not a sheet or cover: `PlayerPresentationHost` (`Views/PlayerPresentation.swift`) is a root overlay, so
  the app keeps rendering underneath. `PlayerTransitionCoordinator.shared` owns the one `progress` value (0 = full
  screen, 1 = Mini Player); the drag writes it directly, taps and releases spring it, and the player is removed only in
  the close animation's completion. Every frame, radius and opacity comes from `PlayerCollapseGeometry` (OpenTuneCore,
  tested per intermediate stage) — change a curve there, never with a local animation. `PlayerCollapseSurface` is
  `Animatable` on `progress`, so animated and dragged paths are identical. The artwork tile is the shared element
  (`playerCollapsingArtwork`: one view, scaled and moved into the frame the live `MiniPlayer` reports); layers fade
  through `playerCollapseFade(_:)`; drags attach with `playerDismissalDrag()` (header, artwork, title row — never the
  dock or a scrolling pane). Don't read `progress` in `RootView` or `PlayerView` bodies.
- The player header's centre title is the playback source, never the song: every `player.play(_:from:source:)` and
  `ShuffleModePresenter.activate(…source:)` call passes a `PlaybackSource` (`.route` / `.library` when there is a page
  to return to, `.named(_:icon:)` otherwise — "Recently Played", "Top Tracks", the artist, the playlist). The title is
  saved with the session; with no source the header reads "Now Playing". New play call sites must pass one.
- AutoMix (formerly Transition Studio; type names keep `Transition…`) animates the artwork only while
  `Player.activeTransitionPlan` is non-nil: pull-back and dim, `AutoMixBadge`, spring forward on handover.
- The player has one options menu (header ellipsis: DJ, sleep, speed, song actions). Its arrangement is flat:
  header (close, playback source, ellipsis), the artwork, the line being sung, the title row (explicit badge, artists,
  like check), then the playback dock — a flat seek bar with elapsed/remaining time, the transport row, and a bottom
  row of Lyrics / AirPlay / Queue, evenly spaced. The bottom row switches panes; AirPlay opens `MediaOutputView` (every
  output the audio session reports with its check, whether the system detects other devices, the device volume, and the
  session's real format and channel count). It has no song actions. Switching output is always iOS's (the system
  picker); the sheet only adds the receivers it can hear over Bonjour (`_airplay._tcp`, hence `NSBonjourServices` and the
  local-network usage string in `project.yml`). The title's like check is filled with the accent (dark check) when liked, an outline otherwise, in the player and the Mini Player alike; it likes the song on the first tap and opens Add to
  Playlist ("Add this Song to:") on the second, so un-liking lives only in the options menu. The DJ, Volume, Music
  Haptics and Track Info live in the options menu. A live DJ chip under the title opens
  the DJ controls, which show the real speaking indicator. Tapping any lyric line seeks to it (and starts playback when
  paused); the lyrics pane keeps the floating translate control and the compact Sing controls, and after three idle
  seconds fades its header, the translate/Sing controls and the whole dock away, leaving the words over the artwork
  wash until a tap or a scroll brings them back. A changed line rises in from below under the artwork and springs into
  place in the lyrics pane — deliberately two different animations.
- The DJ is a library entry as well as a player control: `DJLibraryCard` sits at the top of the Library's
  Playlists tab (only while the search field is empty), reads like a playlist card, turns the session on with
  one tap, and — once on — keeps "Change It Up" (`DJSession.regenerate()`, a new direction and queue) and
  "End". The Library's DJ toolbar button only appears while a session is active and just opens its controls.

- Video: imported `.mp4/.m4v/.mov` files with a video track play through `Player`'s AVPlayer (never the engine) and
  publish `Player.videoSurface`; `RootView` mirrors it into `VideoPlayback.shared`, which presents `VideoPlayerView` as a
  full-screen cover and makes `PlayerTransitionCoordinator.open` route there instead of `PlayerView`. Audio-only MP4s are
  renamed to `.m4a` at import. Landscape is allowed only while the viewer is up (`OrientationController`, consulted by
  `OpenTuneAppDelegate`); everything else stays portrait on iPhone.
- Screenshot sharing: screens publish what they show with `.screenshotShareContext(_:)` (player song / lyrics, local
  playlist, artist, video). On `userDidTakeScreenshotNotification`, `ScreenshotShareCenter` presents `UIShareLyricsData`
  (song + lyrics cards) or `UISharePlaylistData` (playlist + artist cards). They offer card styling, Save Image and Copy
  Image only — no share-target rows or collaborator invites.
- Library: "Import Media" lives in the Imported page (toolbar and empty state) and accepts any audio, MP4/MOV video and ZIP.

## Performance

- Views that only command the player use `@PlayerHandle` (no subscription). Rows observe
  `NowPlayingStatus`; playhead readers use `ProgressReader`. Use `@EnvironmentObject Player` only
  where player state is drawn.
- `Library.refresh()` stays cheap: mirrors plus O(1) lookup tables (`likedIds`, `downloadedIds`,
  `playCounts`, `addedDates`). Mixes, collections and statistics are rebuilt off the main actor by
  `scheduleDerivedRefresh`. Don't add per-row scans or store calls to row bodies or sort comparators.
- Bulk changes go through one write and one refresh (`Library.add(_:[Song])`, `remove(_:from:)` with
  ids, `createPlaylist(_:description:songs:)`, `unlike`, `removeDownloads`) — never a loop of single calls.
- Library Intelligence reads `library.intelligenceStore`; never open a second `LibraryStore` on the library file.
- Lists of songs use `songs.indexed` (unique per-occurrence ids): duplicate row ids crash `List`.
- No live `.blur` on large or animating views; full-screen backdrops use `BlurredArtworkCache` /
  `ArtworkBackdrop` (`LiquidGlass.swift`).
- Callbacks that frameworks invoke off the main thread (audio node completions, KVO, CoreHaptics
  handlers) are marked `@Sendable` inside `@MainActor` types, or Swift 6 traps on entry.
- "Add to {playlist}" suggestions come from `PlaylistSuggestionStore`: prewarmed at launch, cached in
  `Caches/OpenTune/playlist-suggestions.json`. The section view reads the store; it does not search itself.
- Global caching is coordinated by `GlobalCacheManager` (`OpenTune/OpenTune/Cache/GlobalCacheManager.swift`)
  and `CoreCacheSubsystem` (`OpenTuneCore/Sources/OpenTuneCore/CoreCacheSubsystem.swift`):
  disposable caches (`ArtworkCache`, `CatalogCache`, `DiscoveryCache`, `IntelligenceCache`, `LyricsCache`,
  `LyricsTranslationManager`, `SearchCache`, `PlaylistCache`) live strictly under `Caches/OpenTune/`,
  while authoritative user data (`library.json`, `Downloads/`, `Imported/`, `PlaylistArtwork/`, `CustomLyrics/`)
  stays in `Application Support/OpenTune/`.
- Downloads run through the centralized `DownloadManager` / `DownloadScheduler` / `DownloadStore` /
  `DownloadWorker` / `DownloadValidator` / `DownloadRecoveryManager` pipeline in `OpenTuneCore` and broadcast
  throttled UI state through `DownloadProgressObserver` (`OpenTune/OpenTune/Playback/DownloadProgressObserver.swift`),
  decoupled from `Library` so byte-progress updates never invalidate unrelated SwiftUI views.
- Background tasks, AI, cache warmup, lyrics translation, and vocal separation are scheduled through
  `BackgroundWorkCoordinator` (`OpenTuneCore/Sources/OpenTuneCore/BackgroundWorkCoordinator.swift`), yielding
  to active playback startup, Low Power Mode, thermal pressure, and memory warnings.
- Structured logging goes through `OpenTuneLog` (`os.Logger` with URL redaction) and runtime telemetry /
  crash & hang diagnostics are collected via `MetricKitSubscriber` (`OpenTune/OpenTune/Integration/MetricKitSubscriber.swift`).

## Playback & streams

- `Innertube` resolves streams through `allPlayerClients` in order, VISIONOS first. YouTube serves only about the
  first minute of a direct URL from clients that need a PO token, so every direct stream is probed
  (`servesWholeFile`) before it is used; a client that fails is parked in `restrictedClients` and the next one is
  tried. A 403 during playback or a download goes through `Innertube.reportStreamBlocked(_:)`, never a plain
  `invalidateStream`. When streams break again, check which client yt-dlp currently uses without a PO token.
- A stream that stops for good sets `Player.streamNeedsReload` and reports not playing; `toggle()` reloads at the
  current position. Never leave `isPlaying` true for a dead item.
- Music Haptics (`MusicHapticsManager`): Apple's haptic track when the system setting is on and `ISRCResolver`
  (Deezer public search, cached in `Caches/OpenTune/isrc.json`) identifies the recording; otherwise an on-device beat
  timeline (`HapticTimelineAnalyzer` / `HapticTimelineStore`, `Caches/OpenTune/Haptics/`) played against
  `Player.precisePosition`. Streamed songs are analyzed only off cellular, in the foreground, while playing.

## Playlists & intelligence

- "Generate Playlist" (`GeneratePlaylistView`, `PlaylistGenerator` in Core) replaced Smart Playlists and the
  "Describe it" field in New Playlist. Smart Playlist UI and CRUD are gone; `SmartPlaylist` / `SmartPlaylistRule`
  remain only as the persisted document field and as the rule engine behind library prompts
  (`LibraryIntelligence.libraryFilter`, `LibraryStore.evaluate`).
- Generated and "Ask for Music" results have no upper song cap; `PlaylistGenerator.minimumSongs` (5) is the floor
  that triggers broader queries. Genre, mood and language filters steer searches — the catalogue has no such
  metadata to verify against, and the UI says so.
- Apple Intelligence surfaces use `IntelligenceSymbol` and `.intelligenceCard()` (`LiquidGlass.swift`).
- Lyrics translation engine is `LyricsTranslationEngine` (Apple Translation / On Device Models / Fastest), routed by
  `RoutedLyricsTranslator`; "Fastest" races both and keeps the first complete result.

## Appearance

- The accent lives in `AccentStore` (`@Observable`); `AppTheme.accent` / `textAccent` read it, so any view body that
  uses them updates as soon as `AccentStore.shared.select(_:)` runs. Don't cache the accent in a stored property.
- Appearance → Accent Color → **Match Songs Color** (`AccentStore.setMatchSongColor`) hands the accent to
  `SongColorAccent`, which resolves the playing song's artwork colour through `ArtworkColorExtractor` and replaces it on
  every track change. Choosing a swatch or a custom colour turns the match off; the artwork colour is lifted to stay a
  readable control tint rather than used raw.
- Appearance → Tab Bar → "Show Tab Labels" persists `AppearanceStore.showTabLabelsKey` (default on) and is applied by
  `OpenTuneTabLabel` in `RootView` as a `TabView` label: titles on draws `Label`, titles off draws only the icon and keeps
  the destination's accessibility label. The tab bar stays the system one. Its capsule is 68% of the screen width at the
  system height (`TabBarTitleController.applyCapsuleWidth`): the system ignores `itemPositioning` and layout margins and
  sizes the capsule from the bar's bounds, so a horizontal `transform` narrows the bounds and the inverse
  `sublayerTransform` draws it undistorted. The Mini Player accessory is a sibling and stays wider.
- Pane switches (Now Playing / Lyrics / Queue) use `paneTransition` (fade up from 98.5%, quick fade out) under a
  0.26 s `.smooth` animation; the dock is one persistent view outside the pane branches so it never re-animates.
  The transport row spans the full width and the Lyrics / output / Queue row sits in equal thirds; the output glyph
  is the system route picker's own (drawn, not tappable) and the tap opens `MediaOutputView`.
- Playlist pages take their colour from the playlist cover: a custom cover through
  `ArtworkColorExtractor.playlistCoverColor(fileURL:)`, the automatic 2×2 cover through
  `PlaylistBackdrop.colorPlaylistViewBackdrop()` → `ArtworkColorExtractor.colorPlaylistViewBackdrop(_:)`, which weighs the
  four images equally and keeps their dominant vivid hue (`blendedTint`) instead of averaging them to grey.
- Connection badges (`ConnectionStatusAlert`) sit below the tab bar: `RootView` lifts the tab bar with
  `safeAreaPadding(.bottom, reservedHeight)` and overlays a glass capsule over a light material fade, so pages keep
  drawing underneath.
- Now Playing is tinted by its own artwork: `NowPlayingBackdrop` blurs and enlarges a small copy of the cover
  (`NowPlayingWashCache`) so the screen takes its colours with a ghost of its shapes, under a graduated scrim. The
  background is colour only — animated artwork belongs to the artwork tile (`MotionArtworkView`), where a genuine clip
  replaces the still outright and the still is drawn only while motion artwork is off, absent or paused away. Never
  reintroduce dominant-colour/MeshGradient backgrounds, put a video back behind the player, use the accent as the
  background, or draw the cover itself at readable size behind the interface.

## Listenify Transfer

- Retired 2026-11-30: the old transfer stack was deleted — `OpenTuneCore/Sources/OpenTuneCore/Transfer/`
  (models/contracts, Parsers, Matching, Persistence, Coordinator, Spotify, AppleMusic, Links),
  `OpenTune/OpenTune/Transfer/` (`MusicTransferService`, wizard/hub/center/session views, the old
  Spotify/Apple Music providers and auth), and its tests. Transfers go through OpenShareSDK only;
  see that section. Playlist export goes through the SDK (`OpenShareExportView`); `TransferExportView` is only a
  wrapper that adds the Done button and "Back Up Entire Library". `TransferExporter` was deleted.
- Share extension: `OpenTune/OpenTuneShare` hands items to the app via the App Group `PendingTransfers/`;
  the app picks them up (`PendingTransferPickup`) and opens them with `OpenShareCenter`.
- `SpotifyConfiguration` in the Core package root is a temporary shim keeping only what
  `OpenShareCenter` still reads; the provider-removal slice deletes it outright when Spotify
  OAuth registration goes away.

## OpenShareSDK

- Standalone local package in `OpenTune/OpenShareSDK` (products `OpenShare`, `OpenShareApple`); it must never import
  `OpenTuneCore`. `OpenShareCore` is Foundation-only; SwiftUI lives in `Sources/OpenShare` behind `#if canImport(SwiftUI)`.
- Verify: `cd OpenTune/OpenShareSDK && swift build` (macOS or Linux for the core). Docs: `OpenShareSDK/Documentation/`.
- The SDK owns the transfer UI (`OpenShareTransferView` → `OSSLinkURLView`, `OSProgressLoadingView`,
  `OSTransferFinishedView`). Listenify only configures and presents it: `OpenTune/OpenTune/OpenShare/`
  (`OpenTuneDestinationAdapter`, `OpenShareCenter`). Don't rebuild those screens in the app.
- Catalog search goes through `MusicCatalogSearch` (OpenTuneCore) for the Search tab and the
  OpenShare adapter alike.
- Only `TransferEngine` mutates an `OpenShareTransferSession`; a track is Done only after the destination accepted
  its insertion. Session and document models change additively, like the library.
- Transfers run in batches of 100 (`OpenShareTransferSession.batchSize`). A provider with the `.batches` capability
  implements `playlistBatch(for:offset:limit:)`; `TransferEngine.loadNextBatch()` appends the next batch to the same
  session, document and destination playlist, and `OSTransferFinishedView` shows "Next Batch" while
  `session.hasNextBatch`. Spotify's later batches go through the embed page's anonymous token and an undocumented
  web-player query (`ProviderLimitations.md`); it can stop working, so failures must leave the playlist intact.
- Export, Sync and Merge are SDK-owned too: `OpenShareExportView`, `OpenShareSyncView`, `OpenShareMergeView` (each
  `init(configuration:)`, no own `NavigationStack`; `…Sheet` wrappers exist for modal use), reached from
  `OpenShareSettingsView` through `SettingsDestination.openShareExport/.openShareSync/.openShareMerge`. They read the
  host library through the optional `OpenSharePlaylistLibrary` capability implemented by `OpenTuneDestinationAdapter`
  (`replaceTracks` = one `Library.setSongs` write).
- Sync: `TransferEngine` records an `OpenShareSyncLink` for every finished URL transfer (`SyncLinkStore`).
  `OpenSharePlaylistDiff` is the pure three-way diff; `PlaylistSyncEngine` applies it with one `replaceTracks`, reads
  back, and restores on mismatch. Removals, reorders, renames and conflicts are never applied without a confirmed
  preview; an incomplete source read never produces removals or moves. Background sync is off by default, runs from the
  `com.opentune.openshare.sync` BGProcessingTask registered in `OpenShareCenter.init`, and only auto-applies additions.
- Merge: `PlaylistMergeEngine` treats two songs as duplicates only when `OpenShareTrackIdentity.compare` says
  `sameRecording`; live/remix/instrumental/acoustic/clean-explicit variants stay separate unless the user collapses
  them, and repeats inside one playlist are kept by default. Unmatched songs are reported, never substituted.
- Spotify and Apple Music in OpenShare need no credentials: the providers read the public playlist pages (see OpenShareSDK `ProviderLimitations.md`). The `SPOTIFY_*` build settings and the MusicKit App Service are no longer used by the transfer flow and can be removed.

- Providers: Listenify registers `OpenShareProviders.all()` — Spotify, Apple Music, Deezer (public API), YouTube /
  YouTube Music, one `OpenShareWebPlaylistProvider` per `OpenShareServiceCatalog` service, and the generic web reader
  last (it refuses catalogued hosts and private network names). Web readers use only what a share page publishes
  (JSON-LD, microdata, `music:song`); a page without a song list throws, nothing is guessed.
- Any app: `OpenShareManager` + `.openShare(_:)` + `OpenShareButton` (`Documentation/OpenShareManager.md`). The hub
  (`OpenShareHubView`, `SettingsDestination.openShareHub`) presents every tool as a sheet — no `NavigationLink` or
  `navigationDestination` inside SDK views, so they stay safe inside `RoutedStack`. Tools produce an
  `OpenSharePlaylist`, write it as a temporary `.openshare` file and open `OpenShareTransferView(.file(url))`; they
  never create playlists themselves.
- UI-only rule: the headless `OpenShareClient.transfer/startTransfer/resumeTransfer/transferNextBatch` throw inside
  `.app`/`.appex` bundles (`OpenShareIntegrationGuard`); keep new interactive features inside the SDK's own views.
- Package floors are iOS 26 / macOS 26. SDK tests: `cd OpenTune/OpenShareSDK && swift test`.

## Listening events & feature seams

- `Player` publishes exactly one `ListeningSession` per track playback on `ListeningEventBus` (Core,
  `Playback/ListeningEventBus.swift`) via `trackListening` / `finishListening`. Every new way a track can end or hand
  over must call `finishListening` before the queue index changes; seeks, loops and reloads must not. Music Memory,
  Listening Statistics and Intelligent Downloads consume the bus — never add a second play-recording path.
- New disposable caches conform to `FeatureCacheParticipant`, live under `FeatureCacheDirectory.url(...)`
  (`Caches/OpenTune/<Name>`) and register with `GlobalCacheManager.shared.register(_:)`: `MotionArtworkCache`,
  `IntelligenceFeatureCache`, `AudioAnalysis`, `ListeningStatistics`, `OfflineMix`. Authoritative data added under
  `Application Support/OpenTune/`: `MusicMemory/`, `MoodStations/`, `ListeningStatistics/`, `IntelligentDownloads/`,
  `AudioProfiles/`, `Transitions/`, `SectionRepeat/`, `MotionArtwork/`.
- Feature pages push through `IntelligenceDestination`, `AudioDestination`, `StatisticsDestination`,
  `OfflineDestination` (each registered once in `RoutedStack`) and the `SettingsDestination` cases.
- Launch entry points (`IntelligenceBootstrap.start`, `AudioBootstrap.start`, `ListeningStatisticsManager.shared.start`,
  `IntelligentDownloadCoordinator.shared.start`) run in `OpenTuneApp.init` and must stay cheap: subscribe, register,
  defer everything else through `BackgroundWorkCoordinator`.

## Intelligence (Music Memory, Intelligent Shuffle, Rediscover, Mood Stations, DJ)

- `MusicMemoryStore` (Core actor) is the only learned-preference store; read it with `snapshot()` /
  `MusicMemoryManager.shared.snapshot`, never rescan history. Logic lives in Core `Intelligence/`; the app side
  (`OpenTune/Intelligence/`) only orchestrates.
- Shuffle: `Player.shuffleMode` + `Player.intelligentShuffleOrder` (set by `IntelligenceBootstrap`);
  `IntelligentShuffle.order` keeps every input song exactly once. Recommendations outside the current list are added
  only when the user turned "Include Recommendations" on.
- Stations and DJ add songs through `Player.appendAutomatic` / `replaceUpcomingWithRadio`; AI output is a search plan,
  never a track — every song is resolved against the catalogue or the library before it is queued.

## Audio (effects, volume, transitions, section repeat)

- Engine graph: sources -> sourceMixer (stereo) -> timePitch -> `EngineEffectsChain` (EQ + shelves, DynamicsProcessor,
  `StageAudioUnit`, Reverb, PeakLimiter) -> mainMixer. A sample-rate change needs `engine.stop()` + `reset()` before
  reconnecting; `AVAudioUnitReverb` rejects mono, so the chain is always stereo.
- `EffectsKernel` (Core) is the single DSP used by `StageAudioUnit` and `StreamEffectsTap`; render code stays
  allocation- and lock-free. Streams are processed only when the tap attached (`Player.effectsPipeline`); HLS never is.
- Normalization gain goes through the kernel (engine/tap) or `AVPlayer.volume` (attenuation only); mainMixer volume
  is the sleep fade only.
- UltraLoud engages `LoudnessMaximizer` (Core, inside `EffectsKernel`): route voicing (`AudioOutputVoicing`, from the
  output port — headphones get extra low end/presence, the built-in speaker a high-pass), a three-band
  subtraction-split leveler, a 1.5 ms look-ahead limiter with a bass-safe hold, and a soft knee to −0.2 dBFS. Its
  tests compare LUFS and intermodulation against the old 24 dB brickwall; keep both assertions passing.
- Engine transitions: `AudioEnginePlayer` defers scheduling the last `transitionReserve` seconds so a premixed
  transition can be appended without restarting the node. Section loops disable transitions, gapless and queue advance.
- Analysis (`AudioAnalysisStore`, `AudioAnalysisCoordinator`) covers local files only, one track at a time, never at launch.

## SonicKit & onboarding sound

- `OpenTune/SonicKit` is a standalone local package (iOS 18 / macOS 15, AVFoundation + Accelerate only; it must
  not import `OpenTuneCore` or `GlassIntroKit`). Every sound is synthesized: `Synthesis/` and `Effects/` are the
  DSP, `Sounds/` composes them into `SonicCue`s, each mastered to a fixed peak with zeroed edges. Rendering is
  pure and seeded, so a cue is the same audio on every launch. Any change to what a cue sounds like bumps
  `SonicConfiguration.synthesisVersion`, which invalidates persisted audio.
- Playback is one `AVAudioSourceNode` (`SonicEngine` / `SonicRenderCore`) mixing finished buffers that start at
  host times. The render path takes no locks and allocates nothing; slots change hands through an atomic state.
  It is separate from the music pipeline on purpose: it never touches `Player`, `AudioEnginePlayer` or
  AudioExperienceKit, and the engine exists only while a session is open.
- The onboarding (`OnLaunchBoard`, Settings -> Open Onboarding and first launch) is `OpenTune/GlassIntroKit`, a
  vendored copy of GlassIntroKit 0.2.0 (see its `NOTICE`). The only change to it is `GlassIntro.onEvent`
  (`GlassIntroEvent`): the intro reports its start, mark, page turns, light, ending and end, with the times of
  what follows on its own clock. Do not change its drawing or timing; add an event if sound needs another moment.
- `OnboardingSoundDirector` (`OpenTune/OpenTune/Audio/`) turns each event into an `OnboardingSound` timeline and
  schedules it against the host time the event arrived at. Never drive onboarding sound from a timer, a view's
  `onAppear` or a `task`: only from `GlassIntro.onEvent`. One session per run; `.ended` rings out (finished) or
  fades (skipped, interrupted).
- SonicKit never configures `AVAudioSession`. It asks `SonicAudioSessionCoordinating` (the director), which asks
  `Player`: with music or radio playing the sound mixes underneath at reduced gain and the session is untouched;
  with nothing loaded `Player.lendAudioSessionToInterfaceSound()` moves the session to `.ambient` (silent switch
  respected) until `reclaimAudioSessionFromInterfaceSound()`.
- Preference: `com.OpenTune.SonicKit.OnboardingSound.isEnabled` in `UserDefaults` (default on, no Settings UI).
  Reduce Motion and VoiceOver play the gentle score (`OnboardingSound.reduced…`).
- Generated audio persists in `Application Support/OpenTune/SonicKit/<fingerprint>/` (excluded from backup) only
  until the welcome has been seen, then it is deleted and replays render in memory: the full set is about 34 MB
  and takes under a second to regenerate.

## Listening Statistics

- `ListeningStatisticsManager` (app) feeds `ListeningStatisticsStore` (Core actor) from the bus. Authoritative data:
  `events-YYYY-MM.jsonl` append-only log, `songs.jsonl`, `rollup-YYYY-MM.json`, `index.json`.
- Period queries combine daily roll-ups; never scan raw events outside Timeline pages, day detail and rebuild.
  Aggregates must stay a pure, order-independent function of the log.
- Imported legacy plays carry no listening time; never estimate it.

## Offline Mix & Intelligent Downloads

- `IntelligentDownloadCoordinator` plans with `IntelligentDownloadPlanner` and enqueues through
  `Library.downloadAll(_:batchTitle:origin: .automatic)`; provenance lives in `IntelligentDownloads/ledger.json` and only
  ledger-owned files are ever auto-removed. Off by default.
- `OfflineMixStore` + `OfflineMixGenerator` use verified local tracks only (record + file size match + no incomplete job).

## Motion Artwork

- `MotionArtworkManager` resolves user-supplied loops (`Application Support/OpenTune/MotionArtwork/`), embedded
  video in imported files, and album animation published on the Apple Music album page (`MotionArtworkRemoteProvider`).
  MusicKit exposes no public motion-artwork property in the current SDK. `MotionArtworkRemoteProvider` resolves it through
  the Apple Music catalog API (`amp-api.music.apple.com`, anonymous web bearer token read from the web player's own assets),
  inspecting every returned album, song and `songs[].relationships.albums.data` record for an `editorialVideo` HLS URL
  instead of stopping at the first match without one, and falls back to the album page markup only when the token cannot be
  read. Both renditions are supported: `prefersTall` asks for the 3:4 clip and 1:1 is the artwork-tile default,
  variant parsing accepts any aspect ratio, and the whole fragmented MP4 is downloaded at once (the playlist addresses one
  file by byte ranges). Cache identities are keyed `v2:<rendition>:…`, and discovery reports found / absent / transport
  failure separately, so only a confirmed absence is written to the negative cache. It must never fetch only the `#EXT-X-MAP` init segment — that has no frames — and
  `MotionArtworkProcessor.isMotionVideo` gates every asset before it is stored or presented, so a still is never reported
  as animated artwork. A page without an animation, or a transport failure, is not the same thing: failures are never
  written to the negative cache. `MotionArtworkView` pauses when covered (`.motionArtworkCovered`), for Reduce Motion, Low Power
  Mode and thermal pressure; the system Now Playing entry uses `MPMediaItemAnimatedArtwork` (1x1 key).

## Feature flags

- Every feature flag lives in one place: `OpenTune/CloudShared/FeatureFlagsList.plist`, shared by
  the iOS and macOS targets. `OpenTune/CloudShared/FeatureFlags.swift` is the only code that reads
  it; features ask `FeatureFlags.isEnabled(_:)` and never read the plist or `UserDefaults` directly.
- The plist is the complete, current registry of every system and feature in the app (81 flags).
  Each identifier **always** ends in `isEnabled` and maps to a dictionary:
  - `IsEnabled` (Boolean): `true` turns the feature on, `false` turns it off.
  - `DevelopmentPhase` (String): `Internal`, `Beta` or `Production`.
  - `SupportedPlatform` (String): `iOS`, `macOS` or `Both`.
- Platform enforcement is built in: `FeatureFlags.isEnabled(_:)` returns `false` when the flag's
  `SupportedPlatform` does not match the running app. An `iOS` flag can never switch anything on
  in the macOS build, and vice versa. Use `FeatureFlags.isSupportedOnThisPlatform(_:)` when the
  UI needs to know whether a feature exists at all on this platform.
- Missing keys or entries without the `isEnabled` suffix are off, and an unknown phase reports
  `Internal`, so a malformed plist can never enable or promote a feature by accident.
- Adding a flag:
  1. Add a dictionary entry to `FeatureFlagsList.plist` (e.g. `com.OpenTunes.Example.isEnabled`
     with `IsEnabled` true, `DevelopmentPhase` `Production`, `SupportedPlatform` `Both`).
  2. Add a matching `static let example = "com.OpenTunes.Example.isEnabled"` to `FeatureFlags`.
  3. Gate the feature with `if FeatureFlags.isEnabled(FeatureFlags.example) { … }`.
- Phase badges: `PhaseFeatureStateBadge` (`OpenTune/OpenTune/Views/Components/PhaseFeatureStateBadge.swift`)
  shows a red **Internal** or yellow **Beta** capsule next to a feature's name; `Production` shows
  nothing. Use `FeatureTitleLabel("Name", systemImage: "…", flag: FeatureFlags.example)` for
  Settings-style rows, or place `PhaseFeatureStateBadge(FeatureFlags.example)` in an `HStack`
  beside a feature title. The badge derives its phase from the plist, never from a local switch.
- `com.OpenTunes.FirebaseDiagnostics.isEnabled` is off: it hides the "Check Firebase Connections" entry in iOS
  Settings and the macOS General tab. `SocialDebugView` / `MacFirebaseDebugView` and everything they check are
  untouched; turning the flag on brings the entry back.
- Flags are read once at launch; changing the plist requires a rebuild (or editing the bundled
  copy). Do not add a runtime toggle UI unless asked.
