# WatchSyncEngine 2.0 implementation report

Date: 2026-12-28. Xcode 27.3, watchOS SDK 27.3.

## What changed

- Added the shared `WatchSyncEngine` core under
  `OpenTune/WatchIntegration/Sources/WatchSyncEngine/`:
  `WSEConstants`, `WSEError`, `WSEModels`, `WSEEnvelope`, `WSEPairing`,
  `WSECompression`, `WSESnapshot`, `WSETransaction`, `WSEDeltaEngine`,
  `WSETransferQueue`, `WSEDiagnostics`.
- Added the SwiftPM target and 19 tests in
  `OpenTune/WatchIntegration/Tests/WatchSyncEngineTests/`.
- Added the iPhone layer in `OpenTune/OpenTune/WatchSync/`:
  `WSEStore`, `WSESessionManager`, `WSEExecution`, `WSEPairingManager`,
  `WSEArtworkManager`, `WSELibraryBridge`, `WSEEngineCoordinator` and the
  wire contract `WSEProtocol.md`.
- Rewrote the Listenify Connect watch UI in `OpenTune/OpenTune/WatchConnect/`:
  `LCWWatchIntegration.swift`, `LCWComponents.swift`, `LCWPairingSetupView.swift`,
  `LCWDeviceManagementView.swift`, new `WSEWatchDiagnosticsView.swift`.
- Added the watch layer in `OpenTune/ListenifyWatch/Core/WatchSyncEngine/`:
  `WSEWatchSession`, `WSEWatchStore`, `WSEWatchProcessing`, `WSEWatchEngine`.
- Rewrote watch app wiring and screens: `LWApp`, `LWAppCoordinator`,
  `LWRootView`, `LWSetupViews`, `LWDiagnosticsView`, `LWDownloadsView`,
  plus edits to settings, home, devices, connection state and authorization.
- Added `WKApplicationDelegateAdaptor` / `WatchAppDelegate` background task
  handling for `WKWatchConnectivityRefreshBackgroundTask`.
- Removed the old LCW sync classes on both platforms and the watch
  `LWWakeKeeper` (no extended runtime session, no `self-care` background mode).
- iPhone companion playback bridge: `handleLegacyLCW` now applies
  `playbackCommand` (play, pause, toggle, next, previous, seek, shuffle,
  repeat, play song/playlist/album/artist, like, DJ, smart shuffle) to the real
  `Player` and `Library`, answers `playbackRequest` with a timestamped
  `LCWPlaybackSnapshot` and `LCWQueueSnapshot`, and pushes fresh snapshots when
  playback state changes. `AppPlaybackBridge.register` attaches the player.
- Removed `WKBackgroundModes: [self-care]` from the watch target in
  `OpenTune/project.yml`.

## Root causes addressed

- Old sync stored the whole library in watch connectivity payloads and resent
  full state; large libraries stalled or failed. WSE sends a compressed,
  segmented snapshot once and then deltas.
- Old sync had no durable journal or transfer queue, so interruptions lost
  work. WSE persists revisions, journal, queue and staged snapshot files.
- Old sync progress was not tied to real work. WSE progress comes from actual
  transfer and import counts.
- Old watch code kept the watch awake with an extended runtime session. The new
  app uses watch connectivity background tasks only.

## Performance

- Snapshot compression uses LZFSE by default, with LZ4 and zlib selectable.
- Deltas carry only changed songs/playlists; unchanged items are not sent.
- Artwork is resized and cached with a byte budget.
- Snapshot build, compression and import run off the main actor.
- iPhone idle timer is disabled only during an active foreground sync.

## Migration and trust

- The old LCW pairing record is migrated only when its account scope and device
  identity are valid and the record has not expired. Otherwise the user enters
  a new six-digit code. Legacy authorization grants and settings are still
  accepted over the LCW channel for compatibility.
- Existing persisted models on both apps decode additively.

## Verification

- Tests were not run in this session. The shared test target exists at
  `OpenTune/WatchIntegration/Tests/WatchSyncEngineTests/`.
- iOS simulator build: passed; `ListenifyWatch.app` was embedded under
  `OpenTune.app/Watch/` at version 2.0.3.
- watchOS simulator build: passed.
- Device build and install on Dylan's iPhone: see final delivery notes.
- Not verified: no physical Apple Watch was connected. Hardware pairing,
  snapshot transfer, deltas, mutations, watch playback, artwork and background
  wakeups are untested on watch hardware. Simulator UI was not viewed.
