# WatchFaceKit

WatchFaceKit is Listenify's **Create Watch Face** feature: a SwiftUI gallery and editor for music-inspired watch faces, 25 presets, 29 launch-only WidgetKit complications, a full-screen Watch Face Mode on Apple Watch, and optional native `.watchface` installation through Apple's public ClockKit API.

It is built on existing Listenify services only: the player, library, downloads, SearchKit, artwork cache, statistics/Rewind, Listenify Connect pairing, the single `WCSession`, feature flags, account sync and the cache manager. It adds no second playback engine, library store, `WCSession` delegate or downloading stack.

> **Preview vs native.** In-app previews, the editor, Watch Face Mode and complications are drawn by Listenify. A native Apple Watch face is only offered when `WFKNativeTemplateResolver` finds a **validated `.watchface` package** for the design's preset (bundled, cached, trusted remote download or user import), checksum and compatibility pass, and a paired Apple Watch supports native installation. Listenify never fabricates, edits or unpacks `.watchface` packages, and never claims a face is active on Apple Watch. No genuine templates ship yet: native installation is blocked until they are exported and physically validated; see `WatchFaceKit-NativeInstallationFix.md` and `WatchFaceKit-TemplateAcquisition.md`.

## Feature flag

- Identifier: `com.Listenify.CreateWatchFace.isEnabled`
- Declared in `CloudShared/FeatureFlagsList.plist` (`IsEnabled: true`, `SupportedPlatform: Both`) and `CloudShared/FeatureFlags.swift` (`FeatureFlags.createWatchFace`, in `runtimeReactiveFlags`).
- iPhone: `WFKAppIntegration.availability` reads the flag live. When it is off:
  - the Apple Watch section card, `SettingsDestination.watchFace` content, deep links and document import are blocked;
  - `WFKManager` rejects every mutation with `WFKError.featureDisabled`;
  - `WFKWatchConnectivityAdapter.pushStateToWatch` sends an explicit disabled state (`featureEnabled: false`) to the watch.
- Watch: `WFKSharedFeatureState` (`UserDefaults` key `wfk.feature.enabled`) is the single source. `WFKWatchIntegration` reads it through `WFKFeatureAvailability`.
  - Entry points (menu tile, Watch Face Mode) hide, watch-face deep links are ignored, and Watch Face Mode shows an "off" explanation.
  - Complication widgets read `WFKSharedSnapshot.featureEnabled` and render an "Off" state with no music details.
  - Saved designs, cached artwork and anything installed on Apple Watch are never deleted or modified. Turning the flag back on restores everything from disk.

## Module layout

```
OpenTune/WatchFaceKit/
  Package.swift                      Local SwiftPM package (tools 6.0)
  Sources/WatchFaceKitCore/          Foundation-only core (unit-testable, no UIKit/SwiftUI/WatchConnectivity)
    Core/                            WFKError, WFKFeatureAvailability, WFKConfiguration, WFKConstants, WFKSHA256
    Models/                          Palette, artwork configuration, complications, style, templates, presets, watch face, snapshot
    Installation/                    WFKDesignPackage (.listenifyface), WFKPackageValidator
    Engine/                          Compatibility, validation, template, recommendation, timeline planner
    Native/                          Template registry/validator/provider/resolver, customization coordinator, installation coordinator/state/diagnostics
    Distribution/                    WFKTemplateIntegrityValidator (fingerprints, checksums)
    Storage/                         Store document + outbox codecs/migrators
  Tests/WatchFaceKitCoreTests/       XCTest coverage for Core (incl. WFKNative* tests)
  Resources/                         Bundled into the OpenTune iOS target (project.yml folder references)
    NativeTemplates/                 Developer-provided genuine .watchface exports (modular, photos, analog, other)
    TemplateManifests/               template-catalog.json (5 planned templates) + generated bundled-templates.json
    TemplatePreviews/                Optional native template preview images
  Platform/Shared/                   Compiled into the iOS app and watch app
    Core/                            WFKLog, WFKManager
    Connectivity/                    WFKConnectivityModels, WFKDeviceManager, WFKIncomingFileStager, WFKWatchConnectivityAdapter
    Storage/                         WFKStorageManager, WFKCacheManager, WFKSharedSnapshotStore, WFKSyncManager
    Engine/                          WFKColorExtractionEngine
    Complications/                   WFKPlaybackDataProvider, WFKTimelineManager
    Native/                          WFKNativeTemplateManager, WFKClockKitWatchFaceInstaller
    Distribution/                    WFKTemplateDistributionManager, WFKTemplateDownloadManager, WFKTemplateManifestManager, WFKTemplateCacheManager
  Platform/iOS/                      iPhone app only
    Engine/                          WFKArtworkEngine, WFKPreviewEngine, WFKCreationEngine
    Installation/                    WFKExportManager, WFKImportManager, WFKNativeInstallationModel, WFKPhotoFaceExportManager
    Integration/                     WFKAppIntegration, WFKFeatureCacheParticipant
    Views/                           The 11 Create Watch Face screens and shared components
  Platform/Watch/                    Apple Watch app only
    WFKWatchIntegration.swift        Snapshot publishing, deep-link routing, manager hooks
    WFKInstallationManager.swift     Watch-side install flow using shared WFKClockKitWatchFaceInstaller
    WFKWatchFaceModeView.swift       Watch Face Mode, saved faces list, watch face canvas
    WFKWatchInstallView.swift        Add Watch Face screen on the watch
  Platform/WatchWidgets/             WidgetKit extension only
    WFKComplicationWidgets.swift     Static (watchOS 9+) and configurable (watchOS 10+) complication widgets
```

`OpenTune/project.yml` adds the local package (`packages: WatchFaceKit`, product `WatchFaceKitCore`) and source paths to the `OpenTune`, `ListenifyWatch` and `ListenifyWatchWidgets` targets. `WatchFaceKitCore` is the only code shared by all three. The widget extension compiles only `WFKLog`, `WFKSharedSnapshotStore` and `Platform/WatchWidgets`. The `Resources` folders (`NativeTemplates`, `TemplateManifests`, `TemplatePreviews`) are folder references on the `OpenTune` target only; run `xcodegen generate` after pulling these changes, because the generated `.xcodeproj` is not checked in updated here.

## Presets (25)

All presets live in `WFKPresetCatalog` with ids `com.listenify.face.<slug>`:

`artwork`, `modular`, `analog`, `minimal`, `rewind`, `dj`, `workout`, `offline`, `vinyl`, `neon`, `gradient`, `midnight`, `mono`, `spectrum`, `artist`, `album`, `playlist`, `favorites`, `radio`, `discovery`, `studio`, `classic`, `ambient`, `focus`, `signature`.

Each preset declares:
- category (`artwork`, `information`, `music`, `classic`, `style`, `brand`) and a preview style;
- the exact `WFKCustomizationOption`s the editor may show;
- supported complication slots, artwork capabilities (artwork, custom image, generated palette, dynamic artwork) and keywords;
- `minimumWatchOSVersion` (9.0), compatibility restrictions and an explicit "no validated native template" capability by default.

No preset ships with a native file by default. `WFKNativeTemplateRegistry` is the authoritative metadata source; `WFKNativeTemplateResolver` resolves a preset to a real, checksum-verified and compatible template (bundled → cached → trusted remote download → validated user import → none). `WFKManager.templateEngine` is fed only validated templates from `WFKNativeTemplateManager`, so `nativeSystemFace` still requires an actually validated package, not just a registry entry.

### Adding a preset

1. Add a `make(...)` entry in `Sources/WatchFaceKitCore/Models/WFKPresetCatalog.swift` using the existing builder helpers (`style`, `palette`, option/slot/artwork sets).
2. Keep `id` in the form `com.listenify.face.<slug>` and list its options/slots accurately — the editor only shows options a template supports.
3. Update `WFKPresetCatalogTests` (count and slug checks) if the palette changes.
4. Run `swift test --package-path WatchFaceKit` and `xcodegen generate` in `OpenTune/`.

## Data model

- `WFKWatchFace`: saved design (id, name, templateID, timestamps, `WFKFaceStyle`, complication assignments, compatibility metadata, favorite flag, sync state, revision). Additive `Codable` decoding keeps earlier designs loading.
- `WFKFaceStyle`: palette (`WFKColorPalette`), typography, clock style/position, show-clock flag, artwork configuration, show-complications flag.
- `WFKColorPalette`: primary/secondary/accent/background/text components with WCAG luminance/contrast, auto contrast adjustment (`ensuringContrast`), artwork-derived (`generated`) and deterministic seeded palettes. Text and accent contrast are checked in the editor (4.5:1 text, 3.0:1 accent).
- `WFKArtworkConfiguration`: source (`nowPlaying`, selected song/album/artist/playlist, favorite songs, recently played, most played, downloads, Rewind, custom image, generated palette), reference, crop, position, brightness, contrast, blur, gradient, overlay, dynamic artwork flag.
- `WFKComplicationAssignment`: one kind per slot. Slot → family mapping: corners/circular side slots → circular, center/bottom → rectangular, inline → inline, corner → corner.
- `WFKCompatibilityMetadata`: derived from the validated template registry and the connected watch; `supportsNativeInstallation` requires `nativeSystemFace` plus a native template identifier.
- `WFKDesignStoreDocument` / `WFKOutboxDocument`: versioned storage documents with codecs and migrators.

## The 11 iOS screens

| File | Screen | Purpose |
|---|---|---|
| `WFKMainView.swift` | Create Watch Face home | Connected watch status, Create entry, My Watch Faces, Recommended for You, Featured, Recently Created, Browse Collections, Import, Settings. |
| `WFKFaceGalleryView.swift` | Gallery | Category chips, search, compatibility filtering, favorite presets, live thumbnails, quick preview, opens editor. |
| `WFKCreateWatchFaceView.swift` | Creation flow | Owns the `NavigationStack`: template stage → editor, or opens an existing design/recommendation. |
| `WFKFaceEditorView.swift` | Editor shell | Simulated watch preview header, Music/Style/Shortcuts/Save stages, live validated template, design-only notices, preview and installation sheets. |
| `WFKArtworkPickerView.swift` | Music (Stage B) | Now Playing, favorites, recents, most played, downloads, Rewind, generated palette, song search (SearchKit) and library lists, album, artist, playlist, PhotosPicker custom image. |
| `WFKColorEditorView.swift` | Style (Stage C) | Color pickers with contrast readouts, palette extraction from artwork, crop/position/brightness/contrast/blur/gradient/overlay/dynamic artwork, typography, clock style and position. Only template-supported options are shown. |
| `WFKComplicationEditorView.swift` | Shortcuts (Stage D) | Lists template slots, shows current assignments, sheet of family-compatible complications per slot, None option, remove-all. |
| `WFKFacePreviewView.swift` | Full preview (Stage E) | Live clock (frozen with Reduce Motion), appearance, dimmed display, 40/41/45/49 mm frames, sample vs real data, explicit simulation disclaimer, Add to Apple Watch button shown when a paired watch exists; the installation screen resolves and prepares the template. |
| `WFKInstallationView.swift` | Add to Apple Watch (Stage F) | Consumer installation flow driven by `WFKNativeInstallationModel`: preparing/ready/recoverable error/unsupported states, progress, Add to Apple Watch, native contents and design-only list, compatible alternatives, photo workflow guide, Watch Face Mode option, advanced manual import, DEBUG diagnostics. |
| `WFKMyWatchFacesView.swift` | My Watch Faces | Search, compatibility/collection filters, sort, Edit, Rename, Duplicate, Favorite, Share design, Share native template, Install, Delete with explicit "does not remove Apple Watch faces" messaging. |
| `WFKSettingsView.swift` | Watch Face Settings | Auto color extraction, prefer offline artwork, sync designs/assets, personalized recommendations, complication privacy, preview appearance, reduce preview animations, cache size/clear, reset editor preferences, installation help. |

Shared UI pieces live in `WFKComponents.swift` and `WFKFacePreviewCanvas.swift`.

## Artwork, preview and creation engines

- `WFKArtworkEngine` (iOS): resolves artwork through the existing `ArtworkCache`, prepares watch-size artwork (crop, fit, brightness/contrast, bake-in blur), extracts a palette (`WFKColorExtractionEngine` histogram on a small CGImage sample) and stores it via `WFKStorageManager`. No network stack of its own.
- `WFKPreviewEngine` (iOS, `@MainActor`): renders template/design thumbnails and previews with `ImageRenderer` into the storage preview cache. Coalesces and cancels pending work.
- `WFKCreationEngine` (iOS, `@MainActor`): draft design state, template, validation, artwork image, template switching, artwork apply/clear, palette re-extraction, save through `WFKManager`.
- `WFKAppIntegration` (iOS): wires manager hooks to `WFKWatchConnectivityAdapter`, provides recommendations input, library/playlist/search access, candidate resolution, deep links, incoming files, statistics cache and a `FeatureCacheParticipant` for `GlobalCacheManager`.
- `WFKExportManager` / `WFKImportManager` (iOS): exports `.listenifyface` (sanitized design; third-party artwork is never embedded) and validated native templates; imports with validation, preview and explicit confirm steps.
- `WFKRecommendationEngine` (Core): deterministic, on-device recommendations from favorite artists/albums/playlists, saved faces, listening minutes, time-of-day and device compatibility; no external service.

## Complications (29 types)

Playback (7): Now Playing, Current Song, Current Artist, Current Album, Album Artwork, Playback Status, Open Player.
Library (7): Favorites, Recently Played, Recently Added, Library Shortcut, Playlist Shortcut, Downloaded Music, Offline Library.
DJ & Discovery (5): Launch DJ, Smart Shuffle, Music Discovery, Quick Picks, Internet Radio.
Statistics (6): Listening Time, Songs Played, Top Artist, Top Song, Rewind Summary, Daily Listening Activity.
Device & Downloads (4): Download Status, Offline Availability, Library Sync Status, Listenify Watch Connection.

Rules enforced by `WFKComplicationKind` / `WFKTimelinePlanner`:
- Every complication is **launch-only** (`isInteractive == false`). Tapping opens Listenify at the matching screen through `widgetURL`; there are no in-place playback controls.
- Each kind declares its supported WidgetKit families. The editor filters choices per slot with `WFKValidationEngine.isCompatible`.
- `WFKComplicationPrivacy` (`showDetails`, `initialsOnly`, `hidden`) redacts titles/artist/album/statistics in `WFKTimelinePlanner.content(for:snapshot:)`. Album artwork is only referenced when details are shown.
- `WFKTimelinePlanner` clamps refresh intervals to 15 min…6 h, aligns daily statistics to the next local midnight where later, builds placeholder content, and provides a stable snapshot signature plus `shouldReload` to coalesce reloads.
- `WFKTimelineManager` publishes the snapshot to the App Group, requests `WidgetCenter.reloadTimelines(ofKind:)` only when rendered content changed, coalesces requests for 60 s and never promises immediate refresh.

### WidgetKit extension

`Platform/WatchWidgets/WFKComplicationWidgets.swift` registers two widgets in `ListenifyWatchWidgets`:
- `WFKWatchFaceComplicationWidget` — kind `com.opentune.ios.watch.widgets.watchface`, `StaticConfiguration` (watchOS 9+), always shows Now Playing. This keeps watchOS 9 supported.
- `WFKConfigurableComplicationWidget` — kind `com.opentune.ios.watch.widgets.watchface.configurable`, `AppIntentConfiguration` (watchOS 10+), lets the wearer pick any of the 29 kinds through `WFKComplicationSelectionIntent` (retroactive `AppEnum` conformance on `WFKComplicationKind`).

Both render accessory circular, rectangular, inline and corner families. Content is read from the App Group snapshot; album artwork is read from the App Group `artwork/current-artwork.jpg`. When `snapshot.featureEnabled == false` the widget renders an "Off" state and no details. The extension never fetches and never runs timers.

Note: `project.yml` currently sets the widget extension deployment target to watchOS 10.0, so both widgets are available there. The static widget uses `StaticConfiguration`, so it stays compatible if the extension target is lowered to watchOS 9.

## Watch Face Mode (Apple Watch)

`WFKWatchFaceModeView` is a full-screen **app screen** showing the selected saved design: Listenify-drawn clock (digital/minimal/numeric/analog), artwork or dynamic artwork, colors, assigned complications, playback state and controls (previous, play/pause, next, shuffle), quick actions (My Watch Faces, Add Watch Face, Open DJ) and a listening statistics summary.

- Works on Apple Watch SE and other models without Always-On Display. `isLuminanceReduced` only dims artwork and controls when the system reports a dimmed state; it is never required.
- It never replaces the system watch face, never blocks sleep and never claims automatic native background updates. Dynamic artwork updates while the app is running; native faces do not follow playback.
- Saved designs are synced from the iPhone and cached locally; Watch Face Mode and the saved-faces list work offline.

Reached from the menu tile "Watch Face" (only while the feature is enabled) or deep links `listenify://watch/watch-face-mode`, `watch-face-install`, `watch-face-list`, `watch-face-favorites`, `watch-face-recents`, `watch-face-playlists`, `watch-face-radio`, `watch-face-statistics`, `watch-face-quick-picks`, `watch-face-connection`. `WFKWatchDestination` maps the shared complication destinations (`now-playing`, `library`, `search`, `downloads`, `queue`, `dj`) onto the existing `LWWidgetDestination` handling.

## Native installation flow

Full detail is in `WatchFaceKit-NativeInstallationFix.md`; the template export checklist is in `WatchFaceKit-TemplateAcquisition.md`.

1. **Resolution.** `WFKNativeTemplateResolver` tries validated bundled templates, validated cached downloads, compatible templates from Listenify's trusted distribution service, validated user imports, then none. Each candidate is checked for resource availability, integrity (SHA-256/size), known device/watchOS compatibility, revoked/draft/deprecated status and outdated versions. Remote-only candidates are downloaded automatically.
2. **Automatic preparation.** `WFKNativeTemplateManager` drives `WFKTemplateDistributionManager` (trusted manifest, `WFKTemplateDownloadManager` with progress/dedup/cancel/retry/offline reuse, `WFKTemplateCacheManager` with atomic verified writes, `WFKTemplateIntegrityValidator`). Requests are built only from trusted `PKSUPABASEURL` configuration; manifest URLs are never followed. Cached templates stay available offline; corrupted files are discarded.
3. **State machine.** `WFKNativeInstallationCoordinator` runs `idle → resolvingTemplate → checkingCompatibility → checkingLocalResources → downloadingTemplate → validatingTemplate → readyToInstall → awaitingUserAction → installing → installationRequestSucceeded` with `cancelled`, `unsupported` and `failed` branches, structured cancellation, duplicate prevention and retry. `WFKNativeInstallationModel` exposes it to SwiftUI.
4. **Consumer screen.** `WFKInstallationView` shows preparing, ready, recoverable error and unsupported states, with preview, watch info, compatibility, native customization summary and a prominent **Add to Apple Watch** button. Detailed readiness checks moved into an expandable DEBUG diagnostics section (`WFKNativeDiagnosticsView`, actions to refresh registry, clear cache, revalidate, re-download, import developer template, test install, export sanitized diagnostics). Manual `.watchface` import is under Advanced.
5. **Installation.** After explicit user confirmation and re-validation, `WFKClockKitWatchFaceInstaller` calls the documented `CLKWatchFaceLibrary().addWatchFace(at:)` on the iPhone with the local validated package. Completion is mapped through `CLKWatchFaceLibrary.ErrorDomain` codes 1–5 (notFileURL, invalidFile, permissionDenied, faceNotAvailable, noURL) and sanitized into diagnostics. The watch app's `WFKInstallationManager` shares the same installer for locally stored templates. Success only means Apple accepted the request for its own confirmation prompt; Listenify cannot list, activate, edit or delete faces and never claims the face became active.
6. **Customization distinction.** `WFKNativeCustomizationCoordinator` classifies properties as directly supported, variant-based, manual in Apple's Watch app, Watch Face Mode only, or unsupported. Design-only properties stay in the saved design and are listed before installation; they are never silently discarded. The screen labels its canvas as the Listenify design preview when no genuine native preview exists.
7. **Photo faces.** `WFKPhotoFaceExportManager` renders watch-size artwork (existing `WFKArtworkEngine` + palette overlay) to a JPEG in Exports; `WFKPhotoFaceGuideView` guides Share → Save Image → Photos face in Apple's Watch app. No `.watchface` package is fabricated and no photo-library permission is requested.

### Limitations (deliberate)

- **No bundled templates yet.** The catalog lists 5 planned templates covering all 25 presets, but no genuine `.watchface` files exist. Readiness stays "Not available" until the developer exports, registers and physically validates real files. `WatchFaceKit-TemplateAcquisition.md` lists them.
- **Distribution.** Faces containing Listenify WidgetKit complications must come from a TestFlight/App Store build of Listenify; development builds can use faces with only Apple's own complications. Listenify does not bypass this.
- **No fabricated formats.** Listenify never creates, rewrites or parses `.watchface` files. Without a legitimate template, a design remains a Listenify in-app design with Watch Face Mode and complications.
- **Unknown devices stay unknown.** `WFKDeviceProfile` never guesses Always-On Display or model capabilities for unrecognised identifiers; unknown optional metadata is non-blocking and the documented system installation result decides.
- **Directory packages from WatchConnectivity.** `transferFile` sends one file; directory packages are installed from local storage (`native/` or the iPhone download cache) rather than transferred from iPhone to watch.

## WatchConnectivity (existing single session)

No second `WCSession` delegate is created. The existing WSE sessions were extended with raw hooks:

- `WSESessionManager` (iOS): `setWFKHandlers(message:file:)`, routes raw dictionaries containing `"wfk.envelope"` in `receive(_:)`, and stages files whose metadata carries `"wse.file.kind"` through `WFKIncomingFileStager.stage`.
- `WSEWatchSessionManager` (watch): `onWFKMessage` / `onWFKFile`, routes `"wfk.envelope"` at the top of `deliver(_:)`, and stages files with `"wse.file.kind"` in both the simulator link and `session(_:didReceive:)`.
- `WFKConnectivityCodec` encodes one `WFKSyncMessage` envelope under `wfk.envelope` and plist-safe file metadata keys. Messages are JSON, bounded and validated on receipt.
- Kinds: `hello`, `designUpsert`, `designDelete`, `settingsUpdate`, `snapshotUpdate`, `favoriteTemplates`, `artworkRequest`, `artworkAvailable`, `nativeTemplateAvailable`, `syncAck`.
- Durable delivery: `WFKSyncManager` (actor) keeps a coalescing outbox at `outbox.json` (max 400 entries) with pending/sent/failed tracking and sync-state updates on designs. Sending uses the existing session's `sendRawUserInfo` (durable) plus a best-effort interactive copy; files use the existing `transferFile`.
- Sending states when the flag is off: iPhone pushes `featureEnabled: false` snapshots/hello messages; the watch updates `WFKSharedFeatureState`, hides entry points and publishes a disabled widget snapshot. Local designs are not deleted; offline edits resume when reachable.
- Artwork sync: prepared artwork files are sent after a design when `syncArtworkAssets` is on; the watch requests missing files with `artworkRequest`. Filenames are validated before storage.
- Widget snapshot: `WFKSharedSnapshotStore` (independent of the sync outbox) writes `snapshot.json` and `artwork/` in App Group `group.com.opentune.ios/WatchFaces/`.

## Storage

- iOS root: `Application Support/OpenTune/WatchFaces` → `designs.json`, `designs-backup.json`, `configuration.json`, `outbox.json`, `artwork/`, `native/`, `Incoming/`, `TemplateCache/` (`index.json` + verified downloads, `template-manifest-cache.json`).
- Watch root: `Application Support/OpenTune/Watch/WatchFaces` (same layout).
- Caches: `Caches/OpenTune/WatchFaces` (iOS) / `Caches/OpenTune/Watch/WatchFaces` (watch) → `Previews/`, `Exports/`.
- App Group: `group.com.opentune.ios/WatchFaces/snapshot.json` and `artwork/`.
- All file names are validated (`WFKPackageValidator.isSafeFileName`); reads are bounded and reject symlinks; writes are atomic with capacity checks. Saved designs are excluded from iCloud backup (`isExcludedFromBackup` on cache root only; designs live in Application Support and are included in device backup by the system). Cache clearing removes previews, exports and App Group artwork copies; saved designs, source artwork and installed watch faces are kept.

## Account sync / backup

`BackupSettingsSnapshot` gained an optional `watchFaces` string (base64 `WFKDesignStoreDocument`). It is collected only while the feature flag is on and `syncSavedDesigns` is enabled, capped at 512 KB, and excludes native `.watchface` binaries. On restore, designs are decoded and offered to `WFKManager.applyRemoteDesigns(_:replaceAll:)` after the manager starts; installed watch faces are never part of a backup.

## Watch Face Settings

All `WFKEditorPreferences` fields are backed by behavior:

| Setting | Behavior |
|---|---|
| Automatic Artwork Color Extraction | Applies extracted palettes automatically when artwork is chosen. |
| Prefer Offline Artwork | Prefers downloaded music when resolving automatic artwork sources. |
| Sync Saved Designs | Queues design upserts/deletes to the watch; off keeps designs local (`localOnly`). |
| Sync Artwork Assets | Sends/requests artwork files with designs. |
| Personalized Recommendations | Includes library-derived suggestions; off shows generic Listenify picks. |
| Complication Privacy | Controls redaction in widgets and complication content. |
| Preview Appearance | Default Light/Dark for the full preview. |
| Reduce Preview Animations | Freezes the editor clock (the system Reduce Motion setting also freezes it). |
| Clear Watch Face Cache / Reset Editor Preferences | Clears previews, exports and App Group artwork copies / resets preferences without touching saved designs. |

## Building and testing

The new code was originally authored on Linux; build, test and deployment results from the macOS pass (Xcode 27.3, 2027-01-01) are in `WatchFaceKit-NativeInstallationFix.md` section 11. On a Mac with Xcode 16+ (Swift 6):

```bash
# Register genuine exported templates first (reports missing files)
python3 OpenTune/tools/register_watchface_templates.py --dry-run

# Core unit tests (Foundation-only package; 63 tests, 0 failures on 2027-01-01)
swift test --package-path OpenTune/WatchFaceKit

# Regenerate the Xcode project after project.yml changes
cd OpenTune && xcodegen generate

# Build the app (schemes: OpenTune / ListenifyWatch). Do not pass -sdk for the
# OpenTune scheme: it would force the watch targets to build with the iOS SDK.
xcodebuild -project OpenTune.xcodeproj -scheme OpenTune -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO ARCHS=arm64
xcodebuild -project OpenTune.xcodeproj -scheme ListenifyWatch -destination 'generic/platform=watchOS Simulator' build CODE_SIGNING_ALLOWED=NO ARCHS=arm64

# Management macOS app
cd ../PaidKit/Management && swift build
```

Both simulator builds, the Management build and all core tests passed on macOS 27.4 / Xcode 27.3 on 2027-01-01. The backend migration and `watch-face-templates` function are deployed to ListenifyPro and the public catalog returns an empty list; draft/disabled/revoked entries are never served. No genuine `.watchface` template exists yet, so native installation still cannot be verified on hardware.

New Core tests: `WFKNativeTemplateInfrastructureTests`, `WFKNativeTemplateResolverTests`, `WFKNativeInstallationCoordinatorTests`, `WFKNativeCustomizationAndDiagnosticsTests`. Native install is mocked in tests; mock success is not physical acceptance.

### Manual verification needed on Apple devices

- First build of the iPhone app, Apple Watch app, widget extension and Management macOS app; resolve any SDK signature drift (ClockKit `CLKWatchFaceLibrary` symbol names and error codes, WatchConnectivity hooks, WidgetKit `AppIntentConfiguration`, Swift 6 concurrency warnings, SwiftUI views).
- Deploy the Supabase migration and `watch-face-templates` Edge Function; test the Management **Watch Face Templates** admin flow end to end.
- Export, register and physically test genuine `.watchface` templates on an Apple Watch SE (2nd generation) following `WatchFaceKit-NativeInstallationFix.md` section 10; only then mark them physically validated.
- Bundled, cached, remote-download, offline, corrupted-download, cancellation and retry paths on a physical iPhone.
- Real Camera/Photos artwork, real listening statistics, and real Apple Watch pairing/compatibility.
- Complications on watch faces (all four accessory families), privacy modes, Watch Face Mode on an SE (no AOD) and an AOD-capable watch, and offline syncing through the existing WSE session.
- Backup/restore of saved designs and feature-flag-off behavior on both devices.
