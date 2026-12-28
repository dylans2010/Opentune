# Listenify Watch implementation report

Date: 2026-12-28. Xcode 27.3, watchOS SDK 27.3, XcodeGen 2.49.0.

## Files created

Shared protocol (compiled into both apps, tested as a package):

- `OpenTune/WatchIntegration/Package.swift`
- `OpenTune/WatchIntegration/Sources/WatchIntegration/LCWProtocol.swift`
- `…/LCWModels.swift`
- `…/LCWManifest.swift`
- `…/LCWPairingStateMachine.swift`
- `…/LCWSecurity.swift`
- `OpenTune/WatchIntegration/Tests/WatchIntegrationTests/WatchIntegrationTests.swift`

Watch app (`ListenifyWatch` target, 36 Swift files):

- `App/`: `LWApp`, `LWAppCoordinator`, `LWRootView`, `LWMainView`
- `Models/LWModels.swift`
- `Core/Connectivity/`: `LWConnectivityManager`, `LWMessageRouter`, `LWConnectionStateStore`
- `Core/Pairing/LWPairingManager.swift`
- `Core/Authentication/LWAuthorizationManager.swift`
- `Core/Synchronization/`: `LWSyncController`, `LWMusicSyncEngine`, `LWTransferQueue`, `LWTransferVerifier`, `LWSyncJobStore`
- `Core/Playback/`: `LWPlaybackManager`, `LWPlaybackStateStore`
- `Core/Storage/LWStorage.swift`, `Core/Cache/LWArtworkCache.swift`
- `Core/Capabilities/LWCapabilities.swift`
- `Core/Diagnostics/`: `LWDiagnostics`, `LWDiagnosticsView`
- `Features/`: Home, Now Playing, Library (playlists, albums, artists, songs, favourites, recently played), Search, Queue, Lyrics, DJ, Radio, Downloads, Devices, Settings, Setup
- `Components/LWComponents.swift`, `Extensions/LWHaptics.swift`
- `Resources/Assets.xcassets` (AppIcon single 1024 slot, AccentColor)

iPhone side (`OpenTune/OpenTune/WatchConnect/`):

- `LCWConnectivity.swift`, `LCWPairingCoordinator.swift`, `LCWDeviceRegistry.swift`,
  `LCWAccountBridge.swift`, `LCWMusicSyncCoordinator.swift`, `LCWWatchIntegration.swift`,
  `LCWComponents.swift`, `LCWPairingSetupView.swift`, `LCWConfigurationViews.swift`,
  `LCWSyncViews.swift`, `LCWDeviceManagementView.swift`, `LCWDiagnosticsView.swift`

Documentation: `ListenifyWatch.md`, `ListenifyWatchPairing.md`,
`ListenifyWatchSync.md`, `ListenifyWatchCompatibility.md`, this report.

## Files modified

- `OpenTune/project.yml`: new `ListenifyWatch` target (watchOS 9.0), the
  `WatchIntegration` sources added to the iOS app, the watch app embedded in the
  iOS app, and a `ListenifyWatch` scheme.
- `OpenTune/OpenTune/Sync/DeviceSyncView.swift`: adds the Apple Watch section
  (Pair Apple Watch button or the registered device card). Everything else in
  that screen is unchanged.
- `OpenTune/OpenTune.xcodeproj/project.pbxproj` (regenerated).
- Generated `ListenifyWatch/Info.plist`.

## Existing systems reused

- Listenify Connect (`Sync/DeviceSyncView.swift`, `LocalSyncManager`) — the watch
  section was added inside it; no second device-management system.
- `Library` (`allLibrarySongs`, `likedIds`, `playlists`, `downloads`), `Song`
  (`videoId`, `isLocalTrack`, `thumbnailUrl`), `LocalPlaylist`, `DownloadedSong`,
  `LyricsCache`, `CloudAccountServices.currentAccountID`, `AppTheme`.
- `FeatureFlags.deviceSync` / `.deviceManagement` identifiers and the `Branding`
  rules are respected; no `com.OpenTune.SmartShuffle.isEnabled` rename.
- Storage conventions: `Application Support/OpenTune/…` for authoritative data,
  `Caches/OpenTune/…` for disposable data.

## Architectural decisions

- WatchConnectivity only, one `WCSession` delegate per platform. Listensify
  Connect's Bonjour sync is untouched: it cannot reach watchOS.
- The wire protocol and pairing state machine are shared source, not duplicated
  logic. They are Foundation + CryptoKit only so they can also be tested on
  macOS.
- The watch app does not depend on `OpenTuneCore`: its `Package.swift` platforms
  do not include watchOS, and the watch needs only small DTOs. Nothing from Core
  was rewritten.
- No `@Observable`, no SwiftData on the watch; ObservableObject keeps watchOS 9
  working.
- Honest capability gates: independent playback and independent radio are
  reported unavailable, because Listenify resolves streams on the iPhone and
  provider audio may not be copied to the watch.

## Backend changes

None. No endpoint, rule or entitlement was added. The existing Auth0/Firebase/
Vercel stack cannot issue watch-scoped credentials, so the watch uses a
companion-minted, account-scoped, short-lived grant stored in its Keychain. That
is documented in `ListenifyWatchPairing.md` as the next backend step.

## Implemented

- Watch target with watchOS 9.0 minimum, companion association, icon, scheme,
  and embedding into the iPhone app.
- Application-level pairing: discovery states, handshake, 6-digit confirmation,
  account authorization, device registration, playback mode, music selection,
  automatic sync, storage, preparation, real sync progress, completion, recovery,
  removal, re-pairing, persistence.
- Protocol: versioned envelopes, validation, replay and revision guards, stale
  command refusal, all four transports.
- Synchronization: manifest, incremental diff, priority queue, verification,
  atomic placement, resumable jobs, storage limits, eviction.
- Companion playback: timestamped snapshots, local interpolation, command set,
  queue snapshot, "iPhone not available" state.
- Watch UI: Home, Now Playing, Library, Search, Queue, Lyrics, DJ, Radio,
  Downloads, Devices, Settings, Setup, debug diagnostics.
- iPhone UI: full setup flow, management screen, diagnostics.
- Tests for the shared layer: state machine, session expiry/cancel/mismatch,
  envelope validation, replay, revisions, stale commands, manifest diff and
  priorities, storage math, job bookkeeping, playback interpolation, lyrics
  timeline.

## Unsupported (and shown as unsupported)

- Independent streaming playback and independent internet radio.
- Any DRM-protected audio, or copying provider audio to the watch.
- Complications, Smart Stack and App Intents.
- System volume manipulation.
- Guaranteed background transfer.

## Build results

- `cd OpenTune/WatchIntegration && swift test` — passes (all suites green).
- `xcodebuild -scheme ListenifyWatch -sdk watchsimulator …` — **BUILD SUCCEEDED**.
- `xcodebuild -scheme OpenTune -destination 'generic/platform=iOS Simulator' …` —
  **BUILD SUCCEEDED**, with `OpenTune.app/Watch/ListenifyWatch.app` embedded.
- `xcodebuild -scheme OpenTune -destination 'id=00008150-001A39AE2293401C'
  -allowProvisioningUpdates build` — **BUILD SUCCEEDED** after the watch bundle
  identifier changed to `com.opentune.ios.watch`.
- `xcrun devicectl device install app` on Dylan's iPhone — installed.

## Test results

- Shared protocol tests: pass. They are deterministic and touch no user data.
- No automated UI tests were added for the watch screens.
- No test was run on a watch: `simctl list devices` shows no installed watchOS
  simulator runtime on this Mac.

## Known issues

- `com.opentune.ios.watchkitapp` is registered to another team, so the target
  uses `com.opentune.ios.watch`.
- App Store Connect needs the new watch app record before distribution.
- The iPhone build must not pass `-sdk iphonesimulator` while the watch app is
  embedded.
- New screens are not localized yet.
- The watch screens have not been viewed running.

## Pending physical-device tests

Everything that needs a real watch: first launch on watchOS 9, pairing through
both devices, installation detection, reachability loss and recovery, initial
library and artwork sync, large playlist sync, interrupted transfers, Low Power
Mode, Bluetooth routes, interruptions, background sync, account logout and
switching, accessibility, and each display size.

## Remaining work

1. Complications, Smart Stack and App Intents.
2. Localization of the new screens.
3. A watch-scoped credential exchange on the backend.
4. A provider path that can serve watch-playable audio (only then can independent
   playback become real).
5. Run the full physical test matrix on an Apple Watch SE (2nd generation).

## Crash investigation (2026-12-27)

Crash logs were copied from both devices with `xcrun devicectl device copy from
--domain-type systemCrashLogs`. The iPhone held no OpenTune `.ips` at all for the
session (only resource and stackshot reports), the watch held one
`JetsamEvent` that does not name Listenify, and the app's own
`CrashReports/records.json` could not be read because the iPhone went
unreachable during the copy. So no crash stack was found, and the crash was not
reproduced on a device.

What was changed instead:

- Setup no longer depends on `WCSession.isWatchAppInstalled`, the flag that made
  the pairing screen look broken.
- The two payload mismatches that stopped pairing after the code screen are
  fixed (see `ListenifyWatchPairing.md`).
- The sync report mismatch is fixed (see `ListenifyWatchSync.md`).

Still open: install the new build on the iPhone and the watch and complete one
pairing by hand. The crash is unconfirmed until that run happens.
