# Listenify WatchOS Integration Validation

Date: 2026-12-28 (local, PST)
Environment: macOS host, Xcode 27.3 (27C47), iOS 27.3 (24C64) / watchOS 27.3 (24S308) simulators.
Simulator pair: iPhone 17 `3D06984B-3541-4916-AEFD-A6DFCDFFD568` and Apple Watch SE 3 (44mm)
`FD9E71C5-F2B6-44AC-9D4D-B90CC71D6203` (pair `B3782EBF-0111-45A1-9A78-523A0321BF29`).
App bundle IDs: `com.opentune.ios` and `com.opentune.ios.watch`.

## 1. What was observed before the fixes

- Fresh install of `ListenifyWatch` opened directly on **Enter Pairing Code**
  (`/tmp/shots/watch1.png` in the session). There was no way into the watch app
  without an iPhone pairing; `LWAppCoordinator.resolvedAppState()` returned
  `.needsSetup` when `!engine.isPaired`.
- Native WatchConnectivity is **not paired inside the simulator**. The iPhone app
  logged `WCSessionState ... reachable: NO, paired: NO, appInstalled: NO`, and the
  session callback logged `dropping as pairingIDs no longer match`. No envelope
  could cross between the two simulator apps through `WCSession`.
- A simulator build made with `CODE_SIGNING_ALLOWED=NO` had empty code-signing
  entitlements. Pairing failed at the keychain write with
  `SecItemCopyMatching (-34018) A required entitlement is not present.` and the
  watch received `.pairingRejected` ("Listenify could not authorize this device.").
- No crash report or termination reason from the originally reported
  "entering the six-digit code / syncing" crash was reproduced in this session.
  The code review found real trap risks on the sync/import path:
  `Dictionary(uniqueKeysWithValues:)` in `LWLibraryStore.apply`, `LWLibraryStore.restore`,
  `LWArtworkCache.loadIndex` and `WSEDeltaEngine.diff`. A single duplicate song or
  playlist id in synced or persisted data would end the process.

## 2. Root causes fixed

| Problem | Fix | Files |
| --- | --- | --- |
| Watch app required pairing to start | New onboarding state: `Start Listening` (stand-alone) or `Sync with iPhone` (six-digit code). Pairing later from Settings > Connect to iPhone. | `LWAppCoordinator.swift`, `LWRootView.swift`, `LWSetupViews.swift`, `LWSettingsView.swift`, `LWModels.swift` |
| Duplicate ids trapped the app | All four `uniqueKeysWithValues` lookups now use `uniquingKeysWith`; regression test added. | `LWModels.swift`, `LWArtworkCache.swift`, `WSEDeltaEngine.swift`, `WatchSyncEngineTests.swift` |
| Simulator has no WatchConnectivity link | DEBUG + simulator-only `WSESimulatorLink` (localhost TCP, binary plist frames for dictionaries, message data and files). Both session managers route through it only with `#if DEBUG && targetEnvironment(simulator)`; envelopes, validation, import state machine and library bridge are unchanged. Device and release builds never compile this file. | `WatchSyncEngine/WSESimulatorLink.swift`, `ListenifyWatch/Core/WatchSyncEngine/WSEWatchSession.swift`, `OpenTune/WatchSync/WSESessionManager.swift` |
| Keychain unavailable on unsigned simulator build | Simulator build uses normal ad-hoc simulator signing so `application-identifier` is embedded. No product code change. | build command |
| Watch library was memory-only when unpaired | `LWLibraryStore` persists tracks, playlists, local favourites, local plays and history to `Application Support/OpenTune/Watch/library.json`. Pairing merges local favourites/plays into pending mutations and never clears local data. | `LWModels.swift`, `LWAppCoordinator.swift` |
| Silent redirect of unplayable songs to iPhone | When the iPhone is not paired and no local audio exists, the watch shows "This song is not downloaded to Apple Watch..." instead of sending a companion command. | `LWAppCoordinator.swift` |
| Pairing UI not automatable | Accessibility identifiers `watch.onboarding.start`, `watch.onboarding.sync`, `watch.pairing.code`, `watch.pairing.connect`, `watch.settings.connect`. DEBUG-only launch hooks `-WSEPairingCode`, `-WSEStartStandalone` on watch and `-WSETestFixture` on iPhone. | `LWSetupViews.swift`, `LWSettingsView.swift`, `OpenTuneApp.swift` |

## 3. Test fixture (`WatchSyncTestKit`, DEBUG only)

`OpenTune/OpenTune/WatchSync/WatchSyncTestKit.swift` inserts data through the real
`Library` (no direct watch injection, no sync bypass):

- Playlist **Watch Sync Integration Test**: 25 deterministic synthetic songs
  (`watchsync-test-001` ... `watchsync-test-025`, title `Watch Sync Test Song NNN`,
  artist `Listenify Test Artist`, album `Watch Sync Test Album`, 3:00).
- Second overlapping playlist **Watch Sync Overlap Test** with the first 10 songs.
- 5 favourites and 3 recent plays.
- Controls are in the DEBUG block of the Apple Watch section in Listenify Connect:
  insert fixture, remove fixture, insert a 1,000-song benchmark library, export counts.
- Fixture songs are marked local (`localFileName` set) so the app never starts a
  provider download for them.

## 4. End-to-end result (clean state, both simulators running)

Procedure per run: uninstall both apps, reinstall both fresh, launch iPhone with
`-WSETestFixture` (inserts fixture, starts `WSEEngineCoordinator`, prints a code),
launch Watch with `-WSEPairingCode <code>` after the onboarding view opens the real
code-entry screen.

Result of the 10-run clean-state loop (`/tmp/wse_e2e.sh`):

```
run 1 OK songs=25 playlists=2 fav=5 elapsed=14.5s
run 2 OK songs=25 playlists=2 fav=5 elapsed=13.4s
run 3 OK songs=25 playlists=2 fav=5 elapsed=12.5s
run 4 OK songs=25 playlists=2 fav=5 elapsed=12.2s
run 5 OK songs=25 playlists=2 fav=5 elapsed=13.2s
run 6 OK songs=25 playlists=2 fav=5 elapsed=13.4s
run 7 OK songs=25 playlists=2 fav=5 elapsed=12.7s
run 8 OK songs=25 playlists=2 fav=5 elapsed=12.4s
run 9 OK songs=25 playlists=2 fav=5 elapsed=12.3s
run 10 OK songs=25 playlists=2 fav=5 elapsed=12.8s
```

For each run the watch `library.json` had:

- `revision: 1`, `songs: 25`, playlists `Watch Sync Overlap Test` (10 songs) and
  `Watch Sync Integration Test` (25 songs), 5 favourites, 3 recent plays.
- Playlist order equals library song order (`watchsync-test-001` first,
  `watchsync-test-025` last); metadata matches the fixture.
- The iPhone engine reported `watchState.importedSongCount = 25`,
  `importedPlaylistCount = 2`, `syncState = synchronized`, queue task state `complete`.
- The watch stayed synchronized after terminate + relaunch; the home screen shows the
  synced songs (`/tmp/shots/watch3.png` in the session).

**Phase 17 gate: passed for the simulator pair.**

Stage timings from the watch engine (last run, 25-song fixture, inline snapshot path
because the compressed snapshot is 852 bytes, under the 256 KB threshold):

| Stage | Observed |
| --- | --- |
| Watch `codeSubmitted` -> `pairingApproved` -> `hello` -> `stateReport` -> `manifest` -> `inlineImported` -> `ackComplete` -> `stateReport` | all events in the same second, `2026-12-29T01:31:24Z` |
| `snapshotImport` recorded duration | 0.0093 s (852 bytes compressed; `library.json` 8,872 bytes on watch) |
| Whole loop per clean run (includes two simulator installs, two app launches, 1 s polling granularity, onboarding and UI) | 12.2–14.5 s |

The 12–14.5 s figure covers the automated clean-state loop, not sync alone. The
sync itself completed inside one second on this host. Simulator timings are **not**
proof for a physical Apple Watch.

## 5. Repeated sync without reset

After the 10th clean run the apps were left installed. The watch app was terminated
and relaunched 5 times in a row with the iPhone running:

- Every relaunch: `syncStatus.state = synchronized`, `credential` present, `lastError = nil`.
- No repeated import, no duplicate alert, no crash, library count stayed 25/2.
- Only `hello` and `stateReport` events were logged on relaunch, as designed.

## 6. Stand-alone validation (unpaired, iPhone app not installed)

- Fresh watch install, phone app uninstalled: the watch opens on **Listenify**
  onboarding ("Use Apple Watch on its own, or sync your library from iPhone.") with
  `Start Listening` and `Sync with iPhone` (`/tmp/shots/watch_onboarding.png`).
- `Start Listening` sets the persisted `lcw.onboarding.completed` flag and opens the
  main watch app with the iPhone absent: Home shows "iPhone not available", the
  library/queue/settings pages are reachable, no pairing screen blocks use
  (`/tmp/shots/watch_standalone.png`).
- Local library persistence: library data, favourites and played history are saved
  to `Application Support/OpenTune/Watch/library.json`; local favourites and plays are
  replayed to the engine when a pairing is added later.
- Playback: downloaded/local audio plays on the watch through `LWPlaybackManager`
  (existing engine). The watch reports `supportsStreaming = false`: provider streams
  are resolved on the iPhone, so an unpaired watch cannot stream provider songs and
  says so. It never redirects playback to the iPhone silently.

## 7. Automated tests run

- `cd OpenTune/WatchIntegration && swift test`: **27 tests, 0 failures**
  (26 existing + new `testDuplicateIdsNeverTrapDeltaDiff`).
- Simulator Xcode build: `** BUILD SUCCEEDED **` (signed ad-hoc simulator build of
  `OpenTune` with embedded `ListenifyWatch`).
- 10/10 clean-state end-to-end pairing + sync runs (section 4).
- 5/5 repeated sync relaunches without reset (section 5).

## 8. Not done in this pass (honest gaps)

- No crash report from the original user report was captured; the two startup
  blockers above and the duplicate-id traps were fixed from direct observation and
  code inspection.
- The named unit-test list from the request (`testStandaloneLaunchWithoutPairing`
  through `testRepeatedSyncDoesNotCrash`) was not implemented as XCTest cases in the
  app targets; validation was done by the simulator runs above plus the package tests.
- Stand-alone play/pause/seek/next/previous/queue/shuffle/repeat/interruption/
  persistence tests with real audio and iPhone terminated were not run.
- Benchmark runs for 100 / 500 / 1,000 / 5,000 / 10,000-song libraries were not run;
  the fixture generator supports them but only the 25-song fixture was exercised.
- Streaming stays unavailable by design (`supportsStreaming = false`); DJ naming was
  already "DJ" and was not changed.
- Not tested on physical devices.

## 9. Physical-device checklist (Apple Watch SE 2nd gen)

1. Build for device with signing; confirm `WSESimulatorLink` is absent from the
   device binary (`strings ListenifyWatch | grep -i simlink` finds nothing).
2. Watch only, iPhone app deleted/off: install, open, tap Start Listening, check Home,
   Library, Queue, Settings are usable and no pairing screen blocks.
3. Pair over real WatchConnectivity: iPhone Listenify Connect > Pair Apple Watch,
   type the code on the watch; check approval, snapshot transfer, ack and 25 songs.
4. Kill both apps and relaunch; library survives, counts and order match.
5. Measure sync time from code submit to ack; record whether it stays under 4 s and
   under 5 s.
6. Turn off Bluetooth and Wi-Fi on iPhone; watch shows nonblocking status, no repeated
   alert, no automatic pairing restart; retry works after reconnect.
7. Play downloaded audio with iPhone terminated: play/pause/seek/next/previous/queue/
   shuffle/repeat, wrist down, interruption by a call, relaunch persistence.
8. Favourite a song unpaired, then pair: local favourite appears in iPhone library.
9. Try an un-downloaded provider song unpaired: expect the honest notice, no redirect,
   no crash.
