# Watch Sync — Live Simulator Proof (Real Songs)

Date: 2026-12-29 (local, PST)
Devices: iPhone 17 simulator `3D06984B-3541-4916-AEFD-A6DFCDFFD568` and
Apple Watch SE 3 (44mm) simulator `FD9E71C5-F2B6-44AC-9D4D-B90CC71D6203`.

## Watch the recording

`WatchSync_LiveProof_RealSongs_SideBySide.mp4` (18 s, 1281x1000, no audio)

- **Left: iPhone 17 Simulator.** Listenify Connect > Apple Watch > **Pair with
  a code** shows code **386800**. After the watch connects, the phone shows
  **Apple Watch SE 3 (44mm) · Up to Date · Paired · Imported 148 songs · 6
  playlists · Pending changes 0**.
- **Right: Apple Watch SE 3 Simulator.** Listenify launches, opens **Enter
  Pairing Code**, verifies the code, and lands on the library with **Quick
  Picks** showing real songs (Where Ya At (feat. Drake) · Future, Stick Talk ·
  Future, Commas · Future, March Madness · Future).

The watch was launched 32.97 s into the phone recording. It reached
`synchronized` at 40.14 s (7.17 s after launch, includes the cold watch app
start). Snapshot import took 0.0223 s for 12,078 compressed bytes.

## Real song data (no synthetic songs)

- **150 playlist entries, 148 unique real songs, 6 playlists** — real titles,
  artists, albums and durations, read from live catalogues during the run:
  - **Drake** (25) and **The Weeknd** (25): the app's own catalogue search
    (`MusicCatalogSearch` / YouTube Music).
  - **Kendrick Lamar**, **Travis Scott**, **Rihanna**, **Future** (25 each):
    Apple's public iTunes Search API, because YouTube Music answered HTTP 403
    for those queries during the run.
- Overlapping playlists: two songs appear in two artist playlists (King's Dead
  and Like That), which is why 150 entries give 148 unique songs.
- Full song list with album and id for each playlist: `real_songs_on_watch.txt`.

## Watch result (from the watch simulator's own files)

- `syncStatus.state = synchronized`, `lastError = nil`, `pairingError = nil`,
  `retryCount = 0`.
- Playlists on watch: Drake 25, The Weeknd 25, Kendrick Lamar 25, Travis Scott
  25, Rihanna 25, Future 25. No dangling song references.
- Watch events: `codeSubmitted -> approved -> hello -> settings -> stateReport
  -> manifest -> inlineImported -> ackComplete -> stateReport` all in
  2026-12-29T03:20:49Z–03:20:50Z.
- iPhone engine: `importedSongCount = 148`, `importedPlaylistCount = 6`,
  `syncState = synchronized`.

Full text: `summary.txt`.

## Files

| File | What it shows |
| --- | --- |
| `WatchSync_LiveProof_RealSongs_SideBySide.mp4` | Side-by-side recording of the live run |
| `step1_phone_pairing_code.png` | Phone Listenify Connect showing code 386800 |
| `step1_watch_enter_pairing_code.png` | Watch on the real code-entry screen |
| `step2_phone_paired_148_songs.png` | Phone after sync: 148 songs · 6 playlists |
| `step2_watch_synced_quick_picks.png` | Watch library with real songs after sync |
| `step3_both_synced_side_by_side.png` | Both final states side by side |
| `real_songs_on_watch.txt` | Every real song on the watch, by playlist |
| `summary.txt` | Timeline, event logs, counts, playlist contents |

## How the recording was made (limits)

- The iPhone track is a continuous `simctl io recordVideo` capture. The watch
  simulator's own video recorder froze on the lock screen, so the watch track is
  made from real watch simulator screenshots captured live during the same run,
  played back at their capture times.
- The six-digit code is filled on the watch by the DEBUG launch hook
  `-WSEPairingCode`; the phone pairing screen is opened by the DEBUG hook
  `-WSEOpenPairing` and generates the code through the normal pairing path.
- Simulator transport uses the DEBUG-only local TCP link (`WSESimulatorLink`),
  because WatchConnectivity reports `paired = NO` between simulators.
- Simulator results are not proof for a physical Apple Watch; a real-device run
  is still needed.
