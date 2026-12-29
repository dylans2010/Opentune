# Watch Sync — Live Simulator Proof

Date: 2026-12-29 (local, PST)
Devices: iPhone 17 simulator `3D06984B-3541-4916-AEFD-A6DFCDFFD568` and
Apple Watch SE 3 (44mm) simulator `FD9E71C5-F2B6-44AC-9D4D-B90CC71D6203`.

## Watch the recording

`WatchSync_LiveProof_SideBySide.mp4` (20 s, 1281x1000, no audio)

- **Left: iPhone 17 Simulator.** Listenify launches, opens Listenify Connect >
  Apple Watch > **Pair with a code**, and shows pairing code **016153** with its
  two-minute countdown. The last 5 s hold a real screenshot of the same session:
  **Apple Watch SE 3 (44mm) · Up to Date · Paired · Imported 5000 songs · 4
  playlists · Pending changes 0**.
- **Right: Apple Watch SE 3 Simulator.** Listenify launches, opens the real
  **Enter Pairing Code** screen, verifies the code with the iPhone, shows
  **Syncing Your Apple Watch**, then lands on the library with **Quick Picks**
  filled from the synced songs.

The watch was launched 12.17 s into the recording and the watch state reached
`synchronized` 2.49 s later. The actual snapshot transfer plus import took under
one second (`snapshotImport` 0.1018 s for 101,977 compressed bytes).

## What the Watch received

From `Application Support/OpenTune/WatchSyncEngine/watch/` on the watch simulator:

- 5,000 songs (unique, source order preserved), 20 favourites, 9 recent plays.
- 4 playlists: **Watch Sync Integration Test** = 5,000 songs, **Watch Sync Overlap
  Test 1/2/3** = 1,270 songs each.
- `syncStatus.state = synchronized`, `lastError = nil`, `pairingError = nil`,
  `retryCount = 0`.
- Watch event log: `codeSubmitted -> approved -> hello -> settings -> stateReport
  -> manifest -> inlineImported -> ackComplete -> stateReport` all in
  2026-12-29T02:39:33Z–02:39:34Z.
- iPhone engine: `importedSongCount = 5000`, `importedPlaylistCount = 4`,
  `syncState = synchronized`.

Full text: `summary.txt`.

## Files

| File | What it shows |
| --- | --- |
| `WatchSync_LiveProof_SideBySide.mp4` | Side-by-side recording of the live run |
| `step1_watch_enter_pairing_code.png` | Watch on the real code-entry screen |
| `step2_watch_syncing.png` | Watch syncing overlay (cross-fade frame) |
| `step3_watch_synced_library.png` | Watch library after sync |
| `step3_phone_paired_up_to_date.png` | Phone Listenify Connect after sync |
| `step3_both_synced_side_by_side.png` | Both final states side by side |
| `summary.txt` | Timeline, event logs, counts from the run |

## How the recording was made (limits)

- The iPhone track is a continuous `simctl io recordVideo` capture. The watch
  simulator's own video recorder froze on the lock screen, so the watch track is
  made from real watch simulator screenshots captured live about 1–4 times per
  second during the same run, played back at their capture times.
- The six-digit code was typed into the watch automatically by the DEBUG launch
  hook `-WSEPairingCode` (the same code-entry screen, Connect button and iPhone
  verification run). The phone pairing screen was opened by the DEBUG hook
  `-WSEOpenPairing` and generated code `016153` through the normal
  `generatePairingCode()` path.
- Simulator transport uses the DEBUG-only local TCP link (`WSESimulatorLink`),
  because WatchConnectivity reports `paired = NO` between simulators.
- Simulator results are not proof for a physical Apple Watch; a real-device run
  is still needed.
