# WatchFaceKit — Implementation Report

## Summary

Implemented the Create Watch Face feature as a local SwiftPM core (`WatchFaceKitCore`) plus platform code for the iPhone app, Apple Watch app and watch widget extension. The work covers the 25-preset catalog, 11 iOS screens, 3 editing engines, 29 complications, two WidgetKit widgets, Watch Face Mode, ClockKit-based native installation, WatchConnectivity sync on the existing single session, storage/outbox/cache layers, account backup integration, feature flag, settings, deep links, tests and documentation.

**Verification status:** this environment is Linux with no Swift, Xcode, `xcodebuild` or `xcodegen` toolchain. Nothing was compiled, run or tested. All statements about behavior below describe the intended implementation; physical-device and distribution validation remain outstanding.

## New files

### SwiftPM package (`OpenTune/WatchFaceKit/`)
- `Package.swift` — tools 6.0, platforms macOS 14 / iOS 17 / watchOS 9, product `WatchFaceKitCore`, test target `WatchFaceKitCoreTests`.
- `Sources/WatchFaceKitCore/Core/` — `WFKError.swift`, `WFKFeatureAvailability.swift`, `WFKConfiguration.swift` (constants, shared artwork file name, privacy, preview appearance, editor preferences, configuration, device profile, version parsing).
- `Sources/WatchFaceKitCore/Models/` — `WFKColorPalette.swift`, `WFKArtworkConfiguration.swift`, `WFKComplicationSlot.swift`, `WFKComplication.swift`, `WFKFaceStyle.swift`, `WFKFaceTemplate.swift`, `WFKPresetCatalog.swift`, `WFKWatchFace.swift`, `WFKSharedSnapshot.swift`.
- `Sources/WatchFaceKitCore/Installation/` — `WFKDesignPackage.swift` (`.listenifyface` package codec + migrator), `WFKPackageValidator.swift`.
- `Sources/WatchFaceKitCore/Engine/` — `WFKCompatibilityEngine.swift`, `WFKValidationEngine.swift`, `WFKTemplateEngine.swift`, `WFKRecommendationEngine.swift`, `WFKTimelinePlanner.swift`.
- `Sources/WatchFaceKitCore/Storage/` — `WFKStorageModels.swift` (store document, outbox document, codecs, migrator).
- `Tests/WatchFaceKitCoreTests/` — `WFKPresetCatalogTests.swift`, `WFKCompatibilityValidationTests.swift`, `WFKPackageAndCodecTests.swift`, `WFKRecommendationTimelineTests.swift`.

### Shared platform (`Platform/Shared/`)
- `Core/WFKLog.swift` — categorized `os.Logger` wrappers (no personal data).
- `Core/WFKManager.swift` — `@MainActor ObservableObject` design/template/configuration state, save/delete/duplicate/rename/favorite, configuration, remote apply, native template registry, cache accounting, platform hooks.
- `Connectivity/WFKConnectivityModels.swift` — `WFKSyncRole`, `WFKSyncMessage`, `WFKConnectivityCodec`, `WFKSharedFeatureState`.
- `Connectivity/WFKDeviceManager.swift` — connected watch profile and reachability.
- `Connectivity/WFKIncomingFileStager.swift` — safe staging of incoming WSE files.
- `Connectivity/WFKWatchConnectivityAdapter.swift` — iOS and watch adapters over the existing raw WSE hooks (outbox drain, design/settings/snapshot push, artwork transfer/request, native template file receipts, feature-off state).
- `Storage/WFKStorageManager.swift` — local-first layout, safe filenames, bounded reads, atomic writes, artwork/native/export/preview storage, App Group artwork/snapshot helpers, cache clearing.
- `Storage/WFKCacheManager.swift` — bounded LRU memory cache with metrics.
- `Storage/WFKSharedSnapshotStore.swift` — App Group `snapshot.json` and `artwork/` file store with locking and validation.
- `Storage/WFKSyncManager.swift` — actor durable outbox with coalescing, pending/sent/failed states.
- `Engine/WFKColorExtractionEngine.swift` — ImageIO/CoreGraphics histogram palette extraction.
- `Complications/WFKPlaybackDataProvider.swift` — snapshot builders for playback, library, statistics and device.
- `Complications/WFKTimelineManager.swift` — snapshot publishing and coalesced `WidgetCenter` reloads.

### iOS platform (`Platform/iOS/`)
- `Engine/WFKArtworkEngine.swift`, `Engine/WFKPreviewEngine.swift`, `Engine/WFKCreationEngine.swift`.
- `Installation/WFKExportManager.swift`, `Installation/WFKImportManager.swift`.
- `Integration/WFKAppIntegration.swift`.
- `Views/` — 11 screens (`WFKMainView`, `WFKFaceGalleryView`, `WFKCreateWatchFaceView`, `WFKFaceEditorView`, `WFKFacePreviewView`, `WFKComplicationEditorView`, `WFKArtworkPickerView`, `WFKColorEditorView`, `WFKInstallationView`, `WFKMyWatchFacesView`, `WFKSettingsView`) plus `WFKComponents.swift` and `WFKFacePreviewCanvas.swift`.

### Watch platform (`Platform/Watch/`)
- `WFKWatchIntegration.swift` — feature availability from pushed state, manager hooks, App Group snapshot publishing from local playback/library/device + cached statistics, deep-link routing.
- `WFKInstallationManager.swift` — validates the local package and calls `CLKWatchFaceLibrary().addWatchFace(at:)` only after explicit confirmation.
- `WFKWatchFaceModeView.swift` — Watch Face Mode canvas, playback controls, listening summary, saved faces list, watch-side analog clock (SwiftUI shapes only; works on SE without AOD).
- `WFKWatchInstallView.swift` — Add Watch Face screen listing validated templates with confirmation dialog and state feedback.

### Widget extension (`Platform/WatchWidgets/`)
- `WFKComplicationWidgets.swift` — entry factory, static watchOS 9+ widget (Now Playing), configurable watchOS 10+ widget with all 29 complication kinds as an AppEnum, circular/rectangular/inline/corner views, album artwork from App Group, disabled state.

### Docs
- `WatchFaceKit.md`, `WatchFaceKit-ImplementationReport.md`.

## Modified existing files

- `OpenTune/project.yml` — added `WatchFaceKit` package; added `WatchFaceKitCore` dependency and source paths to `OpenTune`, `ListenifyWatch` and `ListenifyWatchWidgets`; added `.listenifyface` exported UTI + document type, and imported `com.apple.watchface` declaration.
- `CloudShared/FeatureFlags.swift` and `CloudShared/FeatureFlagsList.plist` — added `com.Listenify.CreateWatchFace.isEnabled`, reactive at runtime.
- `OpenTune/OpenTune/OpenTuneApp.swift` — bootstraps `WFKAppIntegration`, routes Create Watch Face deep links first, handles `.listenifyface`/`.watchface` file opens.
- `OpenTune/OpenTune/WatchConnect/LCWComponents.swift` — adds a "Create Watch Face" row in the Apple Watch settings section when the flag is on.
- `OpenTune/OpenTune/Views/AppearanceView.swift` — added `SettingsDestination.watchFace` and a flag-gated `WFKMainView()` destination (unavailable view when off).
- `OpenTune/OpenTune/Views/Settings/BackupSettingsCollector.swift` — optional `watchFaces` field in `BackupSettingsSnapshot` (collect + restore, bounded, flag-gated, design-only).
- `OpenTune/OpenTune/WatchSync/WSESessionManager.swift` — WFK message/file handler hooks, `"wfk.envelope"` routing, incoming file staging.
- `OpenTune/ListenifyWatch/Core/WatchSyncEngine/WSEWatchSession.swift` — WFK message/file hooks on the watch session, envelope routing, incoming file staging (simulator + device).
- `OpenTune/ListenifyWatch/App/LWAppCoordinator.swift` — starts `WFKWatchIntegration`, routes watch-face deep links, drains WFK transfer on reachability, refreshes WFK snapshot from the existing widget update path.
- `OpenTune/ListenifyWatch/App/LWMainView.swift` — added `LWPage.watchFace` (hidden in the menu while the feature is off), `WFKWatchFaceModeView` destination, watch-face deep-link routing.
- `OpenTune/ListenifyWatchWidgets/ListenifyWatchWidgets.swift` — registers the static and configurable WatchFaceKit widgets in the bundle.
- Fixed a duplicate `redactedForSharing` extension on `WFKArtworkSource` in `WFKWatchFace.swift` (kept the richer mapping in `WFKArtworkConfiguration.swift`).

## Requirement traceability

| Requirement | Where |
|---|---|
| 25 presets exactly as listed | `WFKPresetCatalog` + `WFKPresetCatalogTests` |
| 11 iOS screens | `Platform/iOS/Views/*` |
| Editor with music/style/complications/preview/save | `WFKCreateWatchFaceView` → `WFKFaceEditorView` + stage views |
| 29 complication types | `WFKComplicationKind` + `WFKRecommendationTimelineTests` count check |
| WidgetKit complications | `WFKComplicationWidgets.swift` (static + configurable, 4 families) |
| Watch Face Mode on watch, works on SE without AOD | `WFKWatchFaceModeView` (SwiftUI/ImageIO only, `isLuminanceReduced` only dims) |
| Native `.watchface` installation via supported API | Import/validate/register → `transferFile` → `WFKInstallationManager` → `CLKWatchFaceLibrary.addWatchFace(at:)` |
| No fabricated packages, no silent installation, no fake claims | `WFKPackageValidator`, `WFKInstallationManager` confirmation parameter, explicit copy in editor/install/help, `WFKCompatibilityEngine` requires validated template |
| Clear simulated vs native separation | `WFKRenderingMode`, compatibility metadata re-derived on save, "Simulated Preview" labels, native badge only for validated templates |
| Feature flag behavior | `com.Listenify.CreateWatchFace.isEnabled`, `WFKManager` guard, hidden entry points, blocked deep links, watch disabled state, widgets "Off", saved designs and installed faces untouched |
| Reuse existing playback/library/downloads/statistics/Rewind/DJ/artwork cache/Connect/feature flags/account sync | `WFKAppIntegration`, `WFKWatchIntegration`, `WFKPlaybackDataProvider`, `WFKArtworkEngine` (uses `ArtworkCache`), `BackupSettingsCollector`, existing `Sessions` via hooks only |
| No duplicate engines/delegates/sessions | Single `WCSession` via WSE hooks; snapshot providers read `Player`/`LWPlaybackManager`; no new player/library/download manager |
| Import/share formats | `.listenifyface` design share package (sanitized), native `.watchface` import/export, system share sheet, document types in `project.yml` |
| WatchConnectivity sync + offline/local-first | `WFKSyncManager` outbox, `WFKWatchConnectivityAdapter`, watch-side local storage and cached designs |
| Storage + cache + privacy | `WFKStorageManager`, `WFKCacheManager`, `WFKSharedSnapshotStore`, `WFKComplicationPrivacy` |
| Recommendations | `WFKRecommendationEngine` + `WFKMainView` "Recommended for You" (on-device, deterministically tested) |
| Settings screen | `WFKSettingsView` + `WFKEditorPreferences` (each switch drives behavior) |
| Backup/account sync | `BackupSettingsSnapshot.watchFaces` |
| Tests | 4 XCTest files covering catalog, compatibility/validation, package/codec safety, recommendations/timeline/privacy/outbox |
| Docs | `WatchFaceKit.md`, this report |

## Known limitations and risks

1. **Not compiled or tested.** The primary risk is SDK signature drift that static review cannot catch: WSE hook names, `CLKWatchFaceLibrary.addWatchFace(at:completionHandler:)`, `containerBackground(for:)` availability, `AppEnum` retroactive conformance requirements, `Image(decorative:scale:)` on watchOS, `SiriNavigator` route, and `WFKDesignStoreCodec`/Core API usage inside the app targets. Fix forward after the first Xcode build.
2. **`.watchface` directory packages over WatchConnectivity.** `transferFile` transfers a single file. Directory-bundle packages cannot be sent iPhone → watch; the iPhone UI explains this and single-file exports work. Directory packages already on the watch can be installed locally. This is documented in the UI, docs and code comments.
3. **App Store/TestFlight distribution.** Native installation of a `.watchface` requires Apple's permission for that face identity in distribution builds. Nothing here bypasses that; settings/help text states it.
4. **watchOS 9 widget configuration.** The static widget shows Now Playing only; choosing among 29 complications requires watchOS 10+ (`AppIntentConfiguration`). All 29 kinds are available as launch-only complications on watchOS 10+. The widget extension target in `project.yml` currently deploys to watchOS 10.0 (unchanged); the static widget is written with `StaticConfiguration` so it remains compatible if that target is lowered to watchOS 9.
5. **Widget refresh timing.** Complications use conservative 15-minute-minimum timelines and never fetch; playback text can lag until WidgetKit reloads. Reload coalescing is 60 s. This is stated in preview/help copy.
6. **Watch Face Mode scope.** It is an app screen with its own clock/artwork/complications, not a system watch face. It does not keep the display awake or replace Apple's clock once the app is not frontmost.
7. **Backup restore timing.** Restored designs are applied in a `Task { @MainActor }` after the manager starts so restore completes without blocking the UI; a very rapid relaunch right after restore could briefly show the pre-restore list.
8. **Retroactive `AppEnum`.** `WFKComplicationKind: @retroactive AppEnum` lives in the widget target. If the Swift compiler mode objects, move the conformance to a widget-only wrapper enum.
9. **`xcodegen` was not run.** `project.yml` was edited by hand; the Info.plist document/UTI entries are generated when XcodeGen runs. Until then, an existing checked-in `Info.plist` will not include the new document types.
10. **Artwork store edge cases.** `WFKArtworkCrop.squareCenter` in Core is currently identical to `.full`; the editor uses explicit crops, but callers relying on `squareCenter` should be reviewed.

## Test coverage (not yet executed)

- `WFKPresetCatalogTests`: 25 unique presets, expected slugs, options/slots/capabilities consistency, no native claims without registry, category coverage, featured/collections sync, hex parsing and seeded palette contrast.
- `WFKCompatibilityValidationTests`: no-watch behavior, watchOS < 9 rejection, Apple Watch SE compatibility without AOD promise, validation only with valid native template, unsafe descriptor rejection, family compatibility, invalid assignment/slot/unknown template rejection, name sanitization/uniqueness, structure and palette validation.
- `WFKPackageAndCodecTests`: design/share encode/decode roundtrips, future schema and garbage rejection, sanitized sharing copy (no favorite/sync/native/remote URL/third-party artwork), safe file name rules, native `.watchface` validation rules (non-empty, extension, missing, remote URL), `.listenifyface` file validation and size limits, outbox roundtrip/bounding/fallback, store document roundtrip.
- `WFKRecommendationTimelineTests`: 29 launch-only complications, Now Playing content/progress/fallbacks, privacy redaction and artwork suppression, statistics/library content, refresh interval clamping, placeholders, snapshot signature/reload coalescing, deterministic unique compatible recommendations and watchOS filtering.

## Next steps

1. On macOS: `swift test --package-path OpenTune/WatchFaceKit`, then `cd OpenTune && xcodegen generate`, then build `OpenTune` and `ListenifyWatch` schemes.
2. Fix compiler/SDK issues surfaced by the build (expected around WatchConnectivity/ClockKit/WidgetKit SDK annotations).
3. Device-test: iPhone editor/save/share/import, watch sync and Watch Face Mode on SE + AOD watch, widget families and privacy, native `.watchface` installation with a real exported package, feature-flag off/on.
4. Validate TestFlight/App Store distribution permission for any bundled or user-provided native face identity.
