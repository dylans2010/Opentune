# Listenify Engine — Model Isolation

This document describes how Listenify keeps third-party Sing vocal-separation
models out of the engine while **Use Listenify Engine** (`sing.useListenifyEngine`)
is enabled. The implementation is an application-level authorization and deletion
design, not an operating-system sandbox.

## 1. Third-party Sing models discovered

The legacy Sing backend (`OpenTune/OpenTuneCore/Sources/OpenTuneCore/Sing/SingModelCatalog.swift`)
defines three third-party models:

| Model | ID | Files | Status |
| --- | --- | --- | --- |
| SCNet (starrytong/SCNet, MIT) | `scnet` | `scnet.int8.onnx` (not downloadable yet) | Catalog entry only; no files bundled |
| UVR MDX-Net Voc FT (Ultimate Vocal Remover, MIT) | `uvr-mdx-voc-ft` | `UVR-MDX-NET-Voc_FT.mlpackage` + Core ML weight/Manifest files | Only downloadable legacy model |
| Open-Unmix UMX-HQ (MIT) | `umxhq` | `vocals.onnx` (not downloadable yet) | Catalog entry only; no files bundled |

No `.mlpackage`, `.mlmodel`, `.mlmodelc` or ONNX model is embedded in the app
bundle or repository (verified with `find OpenTune -iname '*.mlpackage' -o -iname
'*.mlmodelc' -o -iname '*.mlmodel' | head`; the only hit was the unrelated
`CleanMusic/Resources/cmcatalog.cmcat` catalog data file). There are no model
Copy Bundle Resources entries and no model compilation build steps.

## 2. Model storage locations

Legacy model and stem locations:

- `Application Support/OpenTune/SingModels/<model-id>/` — downloaded
  `.mlpackage` files, `download.json`, partial `.part` files and
  `compiled.mlmodelc` (`SingModelManager.modelsDirectory`, `modelDirectory(for:)`,
  `compiledModelURL(for:)`).
- `Library/Caches/OpenTune/SingModels/` — legacy cache model copies if present.
- `Library/Caches/OpenTune/Sing/SingStems/<videoId>/` or
  `<videoId>/vocals.m4a|vocals.wav|instrumental.m4a|instrumental.wav|manifest.json`
  — legacy separated stems (`SingStemCache`).
- App Group `group.com.opentune.ios`: `OpenTune/SingModels`, `Caches/OpenTune/SingModels`,
  `Caches/OpenTune/Sing` if any legacy files exist there.
- Temporary directory: `SingModels/`, `ListenifySingStreams/`,
  `opentune-sing-<UUID>/` (legacy separation scratch folders),
  `listenify-sing-stream-<videoId>` and any leftover `*.mlmodelc` entries.

The native Listenify Engine itself writes no model, stem or processed-audio
files. Its only buffers are preallocated in-memory ring buffers owned by an
`AESingRealtimePlayback` instance and released when the session stops.

## 3. Centralized authorization

`SingBackendAuthorization` (`OpenTune/OpenTuneCore/Sources/OpenTuneCore/Sing/SingBackendAuthorization.swift`)
is the single source of truth for the selected backend:

- Persisted key: `sing.useListenifyEngine` (`SingBackendAuthorization.defaultsKey`).
- `currentBackend`, `isListenifyEnabled`, `currentGeneration`.
- `restoreFromDefaults()` runs at launch before Sing managers are created:
  `OpenTuneApp.init()` calls `SingEngineIsolationController.shared.restoreAtLaunch()`,
  and `Player.configureSingListenifyEngine()` restores authorization before
  touching any Sing manager. The `singBackendKind` property also reads from the
  authorization layer instead of reading UserDefaults independently.
- `setBackend(_:)` persists the choice and increments the generation counter.
- `allowsLegacyModelAccess(_:)` is the runtime gate. While the backend is
  `.listenify`, it returns `false`, records the blocked operation, and increments
  `blockedOperations` (exposed by `diagnostics()`).

### Entry points that pass through the gate

- `SingModelManager` (`OpenTuneCore/Sources/OpenTuneCore/Sing/SingModelManager.swift`):
  `packageURL(for:)`, `compiledModelURL` consumers, `state(of:)`,
  `isReadyOnDisk(_:)`, `preferredReadyModel()`, `preferredDownloadableModel()`,
  `download(_:onProgress:)` and `performDownload(...)` (checked again per file
  before any network request or disk write).
- `VocalSeparationEngine` (`VocalSeparationEngine.swift`): `separate(...)`,
  `prepareModelIfReady()`, `prepareTrackInBackground(...)` and the private
  `loadRunner(for:)` used to compile/load Core ML. A denied call returns early or
  throws `SingError.modelNotConfigured("The legacy Sing engine is disabled while Listenify Engine is enabled.")`
  before `AVAudioFile` or Core ML work starts.
- `SingStemCache` (`SingStemCache.swift`): reads (`stems`, `cachedStems`),
  writes (`store`) and `readyEntries()` are denied; cleanup (`remove`,
  `removeAll`, metrics) remains allowed so deletion is always possible.
- `SingPreparationCoordinator.schedule` — returns and cancels background work.
- `CleanMusicEngine.vocalStems(for:sourceURL:interactive:)` — returns `nil`.
- `LyricsWordTimingEngine.analysisAudioURL(for:sourceAudioURL:settings:)` — uses
  the original source audio, never stems.
- `AESingLegacyAdapter` (`AudioExperienceKit/.../AESing/AESingBackends.swift`):
  its `accessPolicy` closure is injected by `Player` and calls
  `SingBackendAuthorization.shared.allowsLegacyModelAccess("AESingLegacyAdapter")`.
  When the policy denies access, `isAvailable` is false and `activate(videoId:)`
  returns false. `AESingBackendCoordinator.handleUnrecoverableFailure` also checks
  `legacy.accessPolicy` before any confirmation or fallback, so the Listenify
  Engine cannot silently fall back to legacy processing.
- `AESingModelManager` (`AudioExperienceKit/.../AESing/AESingModelManager.swift`)
  is now a no-op compatibility type that never reads, writes or compiles model
  files. `AESingInferenceEngine` no longer imports Core ML and uses only native
  DSP; `AudioExperienceKit` AESing sources contain no Core ML references.

## 4. Asynchronous invalidation and backend transitions

- Every legacy asynchronous operation captures the authorization state at entry
  through `allowsLegacyModelAccess`. Switching to Listenify also calls
  `cancelAllDownloads()` (`SingModelManager`), cancels the preparation task
  (`SingPreparationCoordinator.cancel()`), unloads Core ML models
  (`VocalSeparationEngine.shared.unloadModels()`) and calls
  `SingModelManager.deleteAllLegacyAssets()`.
- The authorization generation increments on every `setBackend` and
  `restoreFromDefaults`. `SingEngineIsolationController.purgeLegacyAssets()`
  captures the generation before deletion and runs a second sweep if the
  generation changed during the purge, so a stale operation started before the
  switch cannot leave assets behind unnoticed.
- Real-time playback sessions already use `AESingSessionManager` session IDs;
  `AESingEngine` stops the previous playback before creating a new one, so stale
  processing results write only to discarded rings.
- When legacy Sing is disabled by the user while the Listenify Engine is
  selected, `Player.setPersistedSingBackend` revokes authorization first, cancels
  and clears legacy UI state, and starts the native engine. The persisted toggle
  survives relaunch.

## 5. Deletion and verification on switch

`OpenTune/OpenTune/Playback/SingEngineIsolationController.swift`:

1. `activateListenifyAndPurge()` sets the backend to `.listenify`.
2. `purgeLegacyAssets()` cancels downloads and preparation, unloads legacy
   models, clears `SingStemCache.shared`, deletes all legacy assets
   (`SingModelManager.deleteAllLegacyAssets()`) and verifies the result
   (`SingModelManager.existingLegacyAssetPaths()`).
3. The report (`removedItems`, `remainingLegacyPaths`, `isClean`) is stored in
   `lastPurgeReport`; if any path remains, `Player` reports an error.

`deleteAllLegacyAssets()` also cancels pending download tasks, clears progress
and error maps, removes the `SingModels` directories in Application Support,
Caches, the App Group container and Temporary, removes legacy stem cache roots,
temporary `opentune-sing-*` folders, `ListenifySingStreams`, and leftover
`*.mlmodelc` files in the temporary directory. It does not touch music
downloads, recordings, user library files, or other features' models.

## 6. Bundled model handling

No third-party Sing model is bundled, so the signed app bundle is never modified
at runtime. The legacy backend is an on-demand acquisition architecture: only
after the user explicitly turns **Use Listenify Engine** off and activates legacy
Sing can `SingModelManager.download` fetch the UVR package. The Listenify Engine
never downloads or compiles a model.

## 7. Model runtime and background tasks

- `AESingEngine.prepareModel()` only warms native FFT setups; it no longer checks
  for or loads a model package (`AudioEnginePlayer.activateRealtimeSing` and
  `Player.activateRealtimeSingForCurrentSong` no longer check `packageURL()`).
- Legacy Core ML loading occurs only inside `VocalSeparationEngine.loadRunner`,
  which is gated; with the Listenify backend active it cannot be reached from
  Sing, Clean Music word timing or background preparation.
- `BackgroundTaskManager` and `SingPreparationCoordinator` schedule work only
  through the guarded methods; `schedule` returns immediately while Listenify is
  active. No model initialization is registered at launch.
- `Player.handleRealtimeSingFailure` keeps the selected backend and schedules a
  native-engine retry with backoff; it never switches to legacy or turns Sing
  off automatically.

## 8. After relaunch and reacquiring legacy models

On launch, `SingEngineIsolationController.restoreAtLaunch()` reads
`sing.useListenifyEngine` before any Sing manager can access files. If Listenify
is still selected, it immediately runs the purge sweep. `restoreFromDefaults()`
increments the generation, so any task that captured a pre-launch authorization
cannot use it.

When the user disables **Use Listenify Engine**:
- `Player.setPersistedSingBackend(.legacy)` sets authorization to `.legacy`,
  stops/pauses the native real-time engine via `AudioEnginePlayer` backend
  switching (`deactivateSingStems` / real-time teardown) and restores the legacy
  preparation UI, which is still present in `SingView` when the toggle is off.
- No model is downloaded until the user enables legacy Sing and the legacy path
  requests `SingModelManager.download`; the existing on-demand download UI and
  preparation progress remain available only in that mode.
  Existing settings (`sing.userEnabled`, `sing.vocalLevel`, auto-preparation) are
  preserved.

## 9. Verification performed

Tests added and run on macOS:

- `OpenTuneCore/Tests/OpenTuneCoreTests/SingTests.swift`:
  `listenifyBackendBlocksAllLegacyModelAndCacheAccess` verifies that while
  `.listenify` is active, model package/read state is unavailable, download
  throws, legacy separation throws before file access, `prepareModelIfReady` and
  `prepareTrackInBackground` are no-ops, stem cache read/write/ready entries are
  denied, `deleteAllLegacyAssets()` removes the model directory, and blocked
  operation diagnostics are recorded.
  `legacyBackendIsRestoredFromPersistedSetting` verifies persistence, relaunch
  restoration, denied access while Listenify is active, and generation
  invalidation when switching back.
- `AudioExperienceKit/Tests/AESingTests/AESingKernelTests.swift`:
  `testNativeEnginePreparesWithoutAnyModelFiles` verifies `AESingEngine`
  prepares with no model directory or files and reports `engineState == .ready`;
  `testLegacyAdapterCannotActivateWhenPolicyDenies` verifies the injected
  authorization policy blocks legacy adapter activation.
- Build verification: `swift build` for `OpenTuneCore`, `swift test --filter
  "SingTests"` (15 tests passed), `swift test --filter AESingKernelTests` (12
  tests passed), and iOS device and macOS app builds succeeded.

## 10. Remaining limitations

- This is application-level authorization, not a kernel/process sandbox. Legacy
  model code still compiles into the app for the explicitly selectable legacy
  backend; a dedicated module or separate process would be needed for stronger
  isolation.
- The Listenify Engine's model-inaccessibility guarantee depends on all model
  access going through the listed managed entry points. A future feature that
  directly calls `MLModel` or `SingModelManager` internals would bypass it.
- `CoreML` system-level caches under the OS container (for example system
  compiled-model caches) are managed by iOS and are not modified; the app never
  loads a model in Listenify mode, so it cannot create or use them.
- No device runtime network/filesystem audit was run with packet capture. The
  filesystem assertions and blocked-operation checks above were run in tests on
  macOS. No bundled model files were found.
