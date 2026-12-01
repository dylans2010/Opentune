# OpenTune — Home Redesign, Lyrics Intelligence & Playback Reliability Update: Implementation Progress

- Launch authorized by Dylan: "Yes, launch on main" (2026-11-30 22:21 PST). That authorizes the launch ONLY.
- Repo: `dylans2010/Opentune`, branch `main`, base remote tip `856cfbcb` (verified clean, just pulled).
- Environment: no Swift toolchain / Xcode on this VM — static-only verification. Mac gate (Xcode build, real Sing inference, real background download, real ZIP import) is Dylan's.
- Deadline (Dylan, 2026-11-30 22:41): everything done by 9AM so he can build in Xcode. Push slice by slice as each lands — never batch into one big end push. If a slice risks missing 9AM, push what is complete and report the remainder plainly. Final report must include the exact remote SHA, what was verified statically, and the ordered Mac checklist.
- Push mechanics while writers run: `push-branch-via-api.py` resolves the remote tip by TREE match and replays only later local commits, so slices can be pushed WITHOUT `git reset --hard` (a reset would wipe running writers' uncommitted work). Local HEAD SHAs differ from remote SHAs with identical trees; final reset to `origin/main` happens only after the last writer lands.

## Owed decisions (launch yes does NOT answer these — do not apply as defaults)

1. Sing model: KEEP the existing UVR default; repair its DSP path. Do NOT switch the default to SCNet (needs the Core ML conversion run on Dylan's Mac first).
2. Navigation: implement the spec's custom glass capsule; Discover folded into Search, not deleted.
3. ZIP library: follow the spec — reuse/integrate a maintained Swift-compatible ZIP library, record the choice and license.
4. Translation target language: use the existing in-app preference if one exists; if none exists, do NOT invent a default — implement plumbing with the language sourced from the existing setting and flag as owed.

## Audit — UI/navigation (complete, 2026-12-01)

- RootView: system `TabView` Home/Discover/Library, `.sidebarAdaptable`, Mini Player via `tabViewBottomAccessory`; no per-tab history persistence; deep links open sheets/covers only, cannot push into a tab path. Search is a `fullScreenCover` owned by RootView.
- No Predictive system exists (zero hits for Predictive/frequentlyAccessed). Nearest feeds: `HomeView.topTracks` (14-day, count ≥2, horizontal shelf) and `Library.recommendedSongs`. Carousel + 2-col grid must be created, not just reordered. Recents first section today is `recentlyPlayedShelf`.
- Library dashboard cards: `shortcutGrid` in `LibraryViews.swift:598-636`, playlists tab only, hidden during search. Removing it orphans Collections + Imported destinations (no toolbar-menu entries) — writer must relocate them. Chips (`tabChips`, FilterChip) stay.
- Playlist backdrop lever is central: `ArtworkBackdrop` in `LiquidGlass.swift:509-553` (single dominant color, max 50% opacity fading to 8%); changing it ripples to all `.artworkBackdrop` call sites unless parameterised. No blurred-image layer there (pattern exists in PlayerBackdrop).
- Symbol-only: Player `bottomBar` (PlayerView:750-790) has `Label("Lyrics", "quote.bubble")` and a decorative `Label("AirPlay", "airplayaudio")` over a 2%-opacity `AVRoutePickerView`. LyricsPane literal is "Report a Problem" (not "Report a Concern"), "Return to Current Line" pill at LyricsPane:719-735, attribution `Text("Lyrics from \(source)")` + conditional `Text("Translated on device")` at :922-958. Discover fold: DJEntryCard, Ask for Music, Mood Stations, mixes, Rediscover, Smart Collections, Offline Mix must move into Search's empty state; `AppTab.discover` removed.
- All three audits complete (2026-12-01 ~06:24 UTC).

## Audit — Sing / Transition / Downloads / Import (complete, 2026-12-01)

- SING ROOT CAUSE CONFIRMED: UVR MDX-Net (only downloadable model, ~33.5 MB) has fftSize 6144 = 2^11×3, not a power of two. `VocalSeparationEngine.performSeparation` guard (L101-104) throws `modelNotConfigured("Invalid model DSP parameters.")` BEFORE `loadRunner` — download succeeds, separation always fails. DSP stack is radix-2-only (`SingFFT.transform` silently returns, `stft` returns 0 frames, `istft` returns silence on non-pow2). Catalog value is NOT a typo: 6144 is MDX-Net's real FFT (bins 3073, segment 262144 = 256×1024). Correct fix: implement non-pow2 FFT (mixed-radix / Bluestein / vDSP_DFT) in SingFFT/SingDSP and update the guard to accept exactly the sizes the new DSP supports — do NOT change fftSize to 4096/8192 (breaks `[1,4,bins,frames]` shape checks), do NOT delete the guard (would silently produce silence). Zero Sing tests exist. Input/output feature names are nil for all models; expected UVR shape `[1,4,3073,256]` unverified against the real gyoom artifact — record names in catalog + models.json. SCNet conversion still pending, Mac-only script. Stem cache short-circuits before model check but can never contain UVR stems in practice.
- TRANSITION: global profile default crossfade 0, gapless true; `automatic` flag exists but OFF by default, toggle only shown when crossfade on, `TransitionPlanner.plan` does nothing automatic without a crossfade. Per-pair overrides in `Application Support/OpenTune/Transitions/transitions.json` via TransitionStore, key `outgoing>incoming`. Engine path premixes only when both files share identical processingFormat (float32 non-interleaved); else two-player fade. Section Repeat disables transitions/gapless; Sing stems block gapless joining.
- DOWNLOADS: no `URLSessionConfiguration.background` anywhere. Foreground `URLSession.data(for:)` in 2 MiB Range pieces; continuation via `beginBackgroundTask` + BGProcessingTask (drain ≤540s). `DownloadJobStore` persists jobs in `downloads-jobs.json` (debounced, atomic, corrupt file moved aside); `resumeOnLaunch` re-queues interrupted jobs. Max 2 concurrent, 3 attempts/job.
- IMPORT: `Library.importLocalAudio` copies one file to `Imported/local-<uuid>.<ext>`, AVURLAsset metadata (failures swallowed), no validation gate, no duplicate detection, per-file failures silently swallowed. Supported: .audio/.mp3/.m4a/.wav/.aiff/flac/aac. NO ZIP handling; no archive library; `OpenTuneCore/Package.swift` has ZERO dependencies; `public.zip-archive` in project.yml is only a playlist document type.

## Audit — Lyrics / DJ / Generate / Cache (complete, 2026-12-01)

- Translation target-language preference EXISTS: `lyrics.translation.targetLanguage` (+ `lyrics.translation.automatic` default true, mode default `.originalAndTranslated`, engine default `.appleTranslation`), `effectiveTargetLanguage()` falls back to system language; UI in `SettingsLyricsView`. → Owed decision 4 is answered by the existing preference; use it.
- Proactive translation is background-only and narrow: BG task `com.opentune.lyrics.refresh` covers 10 downloads + 10 recent; priorities `.nowPlaying/.upcoming/.frequent` exist but have ZERO callers; now-playing translated on demand in LyricsPane.
- Translation cache bugs to fix in slice D: Foundation Models / `.fastest` results are written but never read back (`readEntry` requires provider `apple-translation`); no TTL enforcement despite 60d/180d policy; lyrics-hash validation skipped when source lyrics aren't cached. Cache key is effectively (videoId, target language, lyrics-text hash); stored in disposable `Caches/OpenTune/Translation/`.
- Sync rendering: `ProgressReader` timeline, line timing primary, word sync only for active original line when `line.words` non-empty; translated lines have line timing only. Manual scroll via DragGesture sets `isUserScrolling`, Return pill clears it.
- DJ engine: keyword intent parser, FM planning only for unrecognized steer intents, AI output is search plan only, session restore is direction-only, 2 consecutive skips auto-regenerate, saveAsPlaylist exists. UI is a `List` with hero + instruction card + Up Next.
- Generate Playlist: prompt + Genre 25 / Mood 11 / Language 14 / Era 7 / Activity 10 / Scope / Length; FM plan else fallback queries; genre/mood/language are query steering only (catalogue has no such metadata, UI discloses); no streamability check; `minimumSongs=5`, no upper cap.
- Predictive signals exist: MusicMemory (plays/completions/skips, hourlyPlays[24], weekdayPlays[7], affinity decay), RecommendationEngine (10 collection types, 15 mix types incl. time-of-day, `dominantTimeWindow`), `Library.refreshPersonalizedRecommendations` 15-min throttle → DiscoveryCache snapshot. `hourlyPlays`/`peakHour` NOT consumed by Home path.
- GlobalCacheManager: 8 categories (artwork/catalog/discovery/intelligence/lyrics/translation/search/playlist) under `Caches/OpenTune/`; authoritative data in Application Support. LyricsTranslationManager is NOT a FeatureCacheParticipant (metrics/purge called directly).

## Audit — initial findings (to be expanded by audit subagents)

- 272 Swift files. App in `OpenTune/OpenTune` (SwiftUI), core package `OpenTune/OpenTuneCore`, `OpenTune/Shared`, widgets + share extension. Project generated by xcodegen, never committed.
- RootView: native `TabView` Home/Discover/Library, `tabViewStyle(.sidebarAdaptable)`, Mini Player as `tabViewBottomAccessory`. Search is a `fullScreenCover` owned by RootView.
- Sing root cause (hypothesis, to verify): default/fallback model UVR MDX-Net has `fftSize: 6144`, not a power of two; `VocalSeparationEngine` requires a power-of-two FFT and throws "Invalid model DSP parameters" before inference. SCNet (4096) has no Core ML artifact built (`files: []`); UMX-HQ has no SHA so it cannot be downloaded; no `.mlmodel` bundled. Fix must NOT delete validation — correct DSP handling for the real model (MDX-Net genuinely uses a 6144-bin STFT).
- DownloadManager is foreground URLSession only; no background URLSession config found. BGTask identifiers already exist in Info.plist (`com.opentune.downloads.refresh`, `com.opentune.lyrics.refresh`, …), `UIBackgroundModes: [audio, processing]`.
- No ZIP library in the tree. `public.zip-archive` is already a declared document type.
- LyricsTranslationManager exists (917 lines); LyricsTranslationEngine (Apple Translation / On Device Models / Fastest) routed by RoutedLyricsTranslator. No proactive library-wide preparation confirmed yet.
- GlobalCacheManager + CoreCacheSubsystem coordinate disposable caches under `Caches/OpenTune/`; authoritative data in `Application Support/OpenTune/`.

## Workstreams (§65) — status

| Slice | Scope | Status | Commits |
|---|---|---|---|
| Nav transform (alone) | Custom Home+Search glass capsule + separate circular Library, Discover into Search, floating Mini Player | DONE — uncommitted work verified, committing now | — |
| A — Home | Predictive carousel, Frequently Accessed grid, Recents, dynamic backdrop | DONE — committed, pushing now | — |
| B — Navigation + Player | (merged into nav transform; symbol-only Player controls) | DONE in nav slice (PlayerView bottomBar symbol-only) | — |
| C — DJ + Generate Playlist | Modernize both, preserve engines | DONE — committed locally, push held until all writers finish | — |
| D — Lyrics intelligence | Proactive translation prep, persistent cache, synced animation, symbol-only controls | DONE — committed, pushing now | — |
| E — Downloads | Background URLSession, persistent queue, large-playlist reliability | DONE — committed, pushing now | — |
| F+G — Library + Playlist | Remove top dashboard cards, keep chips, secure ZIP MP3/WAV import, prominent playlist backdrops + `.searchable` "Search {playlistName}" in every Playlist detail view | DONE — committed, pushing now (ZIP library: ZIPFoundation 0.9.21, MIT) | — |
| H — Transition Studio | Automatic transitions for every eligible pair | DONE — committed locally, push held until all writers finish | — |
| I — Sing repair | Root cause + DSP pipeline fix + real inference verification path | DONE — committed, pushing now | — |
| J — Integration + performance | Shared architecture, concurrency, caching, regression, final acceptance | DONE — pushed as `7075c4a3` | — |
| K — EVERY-UI sweep (Dylan, 2026-11-30 22:40 — all-night scope) | Code audit of EVERY View .swift file (54 files found under OpenTune/OpenTune/Views), checking layout, safe areas, light/dark, truncation, spacing, alignment, Liquid Glass usage, empty/loading/error states, Dynamic Type, clean/simple consistency; fix real visual defects in slices on main | DONE — K1/K2/K3 all pushed (19 defects total) | — |

## Artist View audit — owed decisions (Dylan, 2026-11-30 22:40 — do NOT default)

(a) Music Videos: re-added via parser change, or kept excluded.
(b) Vision saliency cropping: built, or centered crop shipped.
(c) Popular play counts: from local stats only, or omitted entirely.

## Scoped addition — Playlist search (Dylan, 2026-11-30 22:29, folded into workstream G)

- In EVERY Playlist detail view, add `.searchable` with prompt `Search {playlistName}` that filters the playlist's own track list by title/artist.
- Keep the artwork-derived backdrop and all existing playlist functionality intact.
- Single writer only: the G slice owns all Playlist files — no second writer touches them. If G already pushed without it, add it as its own follow-up slice on main.
- Note: repo AGENTS.md's `.searchable` cautions concern the Library search field and SearchView's custom field; this requirement is explicitly scoped to Playlist detail views.

## Push log

- `5c952114` — Navigation: Liquid Glass Home+Search capsule, separate Library control, Discover folded into Search (local `424c7356`, same tree). Remote ref verified, local reset to `origin/main`. Files: RootView.swift, SearchView.swift, DiscoverView.swift → MixViews.swift (rename), PlayerView.swift (bottomBar only), AGENTS.md, HOME-REDESIGN-PROGRESS.md. Static-only verification; Mac gate is Dylan's.
- `c9b5ab50` — DJ + Generate Playlist (local `728e3875`, same tree). Pushed without checkout reset (writers still running).
- `e0f5c64d` — Transition Studio automatic transitions (local `5979f246`, same tree). Pushed without checkout reset (writers still running).
- `fee86e35` — Home predictive carousel + Frequently Accessed grid + Recents order (local `d819a1ac`, same tree). Pushed without checkout reset (writers still running).
- `f7f9c9fb` — Lyrics: proactive translation prep, cache fixes, symbol-only controls (local `f2fa5274`, same tree). Pushed without checkout reset (writers still running).
- `2a09258e` — Library: remove dashboard cards, ZIP import, playlist backdrops + search (local `e1a881bb`, same tree). Pushed without checkout reset (writers still running). ZIP library: ZIPFoundation 0.9.21, MIT.
- `73daaa70` — Downloads: genuine background URLSession transfers, persistent queue (local `d8dab9d2`, same tree). Pushed without checkout reset (writers still running).
- `6c301ce4` — Sing: Bluestein FFT repairs 6144-bin UVR path, real model contract (local `f20ab1a8`, same tree). Pushed without checkout reset.
- `7075c4a3` — Integration: Sing bypass fixes, lyric-prep call-ins, transition summary (local `3230a253`, same tree). Pushed without checkout reset.
- `12f40f28` — UI sweep K3 (settings + statistics): 10 visual defects fixed (local `37fb27ce`, same tree). Pushed without checkout reset.
- `bf8065b5` — UI sweep K1 (main flows): 4 visual defects fixed (local `0cf53549`, same tree). Pushed without checkout reset.
- `48e9de84` — UI sweep K2 (intelligence/audio/offline/sing): 5 visual defects fixed (local `33f57afc`, same tree). Pushed without checkout reset. **FINAL: remote `main` is `48e9de84`; all 12 slices landed (nav, DJ/Generate, Transitions, Home, Lyrics, Library/ZIP/Playlist, Downloads, Sing, Integration, UI sweep K1/K2/K3). 19 UI defects fixed in the sweep. Local checkout reset to `origin/main` after this commit; tree clean.**

## Remaining limitations / Mac-gate items

- Xcode build, simulator/device testing, real Sing inference, real background download, real ZIP import: Dylan's Mac gate, not verified here.
- Sing: if the correct fix requires the SCNet Core ML conversion, that runs on Dylan's Mac (`tools/sing/convert-scnet-to-coreml.py`).
