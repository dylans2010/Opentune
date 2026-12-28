# Listenify for watchOS — Experience V2

This document describes the watchOS overhaul: the synchronization pipeline,
the storage fix, independent playback, and the remaining platform limitations.

## Root causes of the original problems

### Slow, unreliable initial sync

The bootstrap path did all expensive work inside the pairing window: the iOS
app encoded the entire library to JSON, compressed it, segmented it and only
then began `WCSession.transferFile` — a system-scheduled transport that may
not start immediately. Every watch reconnect re-ran parts of the same work,
and small snapshots paid the same file-transfer scheduling latency as large
ones.

### The incorrect "insufficient storage" error

`LWCapabilitiesDetector.availableStorage()` (watch) returned `0` whenever
`URLResourceValues.volumeAvailableCapacity` was `nil` — which is the common
case on watchOS, where that key is frequently absent. The `0` flowed into
`WSESnapshotImportPolicy.availableBytes` and `LCWStorageMath.fits`, so
validation compared the real payload size against **0 bytes free** and threw
`insufficientStorage(needed: X, available: 0)`, rendered as "0 KB". The same
pattern existed for audio downloads. Zero was being treated as *measured
empty* rather than *unknown*.

### Remote-controller-first playback

`LWPlaybackManager` only knew how to dispatch `LCWPlaybackCommand`s to the
iPhone. `LWCapabilitiesDetector` hardcoded
`supportsIndependentPlayback = false`, `supportsStreaming = false`,
`supportsOfflinePlayback = false`, and the only `AVPlayer` path
(`LWIndependentPlayer`) was unreachable. Tapping a song on the watch always
controlled the iPhone.

### "AX DJ"

The feature's public name is **DJ**; the AX prefix is an internal engine
detail. User-visible strings in `LWDJView` and `LWHomeView` displayed "AX DJ".

## New synchronization architecture

### `WSEStorageCapacityManager` (shared, `WatchSyncEngine`)

A dedicated capacity manager used by both iOS and watchOS:

- Probes the filesystem that will actually receive writes
  (`attributesOfFileSystem`/`statfs` first — it is what the kernel enforces —
  then `URLResourceValues` capacity keys where the platform provides them).
- Returns `WSEStorageMeasurement { availableBytes: Int64?, isReliable, samples }`.
  **`nil` means unknown, never zero.**
- `decide(requiredBytes:)` returns `.sufficient`, `.insufficient`, or
  `.unknownCapacity`. Unknown capacity never produces an insufficient-storage
  error; bounded writes surface real filesystem errors (including genuine
  `ENOSPC`, which is still reported accurately).
- 5-second measurement cache; `invalidate()` after large writes.
- watchOS lacks `homeDirectoryForCurrentUser` and
  `volumeAvailableCapacityForImportantUsage`; both are handled with
  conditional compilation and an Application Support probe URL.

`WSESnapshotImportPolicy` gained `availableCapacityReliable`; manifest
validation skips the capacity guard when capacity is unknown, and
`WSEWatchProcessing.storeAudio` enforces the Listenify quota plus real write
errors when unreliable. `WSEWatchEngine`, `WSEWatchStore.capabilities()`,
`LWStorage.storageReport()` and the iOS `WSELocalDevice.capabilities()` all
consume the manager.

### `WSEPrecomputedSnapshotManager` (iOS)

`OpenTune/WatchSync/WSEPrecomputedSnapshot.swift` keeps a ready-to-transfer
compressed snapshot on the iPhone:

- **Fingerprint** = library revision + account scope + protocol/schema
  versions + compression algorithm (SHA-256). Account-scoped, so snapshots can
  never leak across accounts; any library mutation bumps the revision and
  invalidates the entry.
- **Payload**: normalized `WSESongLibrarySnapshot` → JSON → LZFSE, stored as
  `payload-<fp>.lzfse` plus a small `.meta` record (sizes, checksum,
  record counts). Persists across launches.
- `prepare(snapshot:accountScope:)` is called on launch, on every library
  change (`handleLibraryChanged`), on Listenify Connect open, and when pairing
  begins. Encoding + compression run detached at `.utility`; the pairing flow
  normally finds the payload already built.
- Stale payloads are cleaned up after each build; an in-flight fingerprint is
  never deleted mid-build.

### Fast bootstrap path

`WSEEngineCoordinator.startBootstrap` first calls
`materializeBundle(...)`, which only does manifest/segment bookkeeping and one
file read — no JSON encode, no compression. On a cache miss it falls back to
the original `WSESnapshotBuilder.build` unchanged. The prepare stage is timed
separately (`snapshotMaterialize` vs `snapshotBuild`) so the win is measurable.

### Adaptive transport — inline snapshots

New shared codec `WSEInlineSnapshot` packs `{manifest, compressedData}` into a
single `sendMessageData` payload. When the negotiated capabilities include
`supportsInlineSnapshots` (both sides now advertise it; `WSECapabilities`
negotiation ANDs the flag), `sendSnapshotTask` delivers small snapshots
inline over the interactive channel instead of `transferFile`, which removes
the system scheduling delay entirely. On any send failure it falls back to
the durable file queue **with the same transferID**, so deduplication makes
double-import impossible. Existing pairs pick up the flag through capability
re-negotiation on `hello` — no re-pairing required
(`WSEPairingManager.updatePeerDevice`, hello handlers in the coordinator).

Larger payloads still use `transferFile`; queued mutations keep using
`transferUserInfo`/`updateApplicationContext`. Watch side:
`WSEWatchSession.didReceiveMessageData` decodes inline envelopes and
`WSEWatchEngine.handleInlineSnapshot` runs the same assembly/commit path as
file segments (`WSEWatchProcessing.assembleAndCommit` inline variant).

Serialization remains the existing compact Codable/JSON + LZFSE pipeline —
normalized song records, playlist membership by ID, no per-record messages,
no Base64 artwork. LZFSE was kept because it is the fastest Apple compression
for this size class; the precomputed cache removes it from the critical path
entirely.

## Comparison with macOS sync

macOS device sync (`OpenTune/macOS`, `LocalSyncModels`, Bonjour
`_opentune-sync._tcp`) wins on speed because it has a real network transport
with large bandwidth and no system-scheduled delivery. The reusable ideas —
normalized snapshot models, revisioned records, checksum-verified transfers —
were already shared through `WatchSyncEngine`. What could not transfer is the
transport itself: `WCSession.transferFile` is scheduled by watchOS, not
streamed, so the watch pipeline compensates with precomputed payloads, inline
messaging for small snapshots, and segment deduplication. No LAN/VPS transport
was added — local-network availability cannot be assumed for a watch app, and
WatchConnectivity remains the correct channel.

## Independent playback — `WPEPlaybackEngine`

`ListenifyWatch/Core/Playback/WPEPlaybackEngine.swift` is the watch's own
player:

- Single `AVPlayer` + explicit ordered queue (`items`, `order`, `cursor`),
  play/pause/resume/next/previous/seek, shuffle (current item pinned first),
  repeat off/all/one, 2 Hz position publishing.
- `AVAudioSession` `.playback` category; activation is retried after
  interruptions; `AVAudioSession.interruptionNotification` pauses and resumes
  on `.shouldResume`; `routeChangeNotification` `.oldDeviceUnavailable`
  (headphones unplugged) pauses rather than blasting speaker audio.
- `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` (play, pause, toggle,
  next, previous, change position) with cached artwork via
  `LWArtworkStore`.
- `UIBackgroundModes: [audio]` added to the watch `Info.plist` (watchOS 9
  minimum preserved) so playback survives wrist-down/display sleep through
  the legitimate audio background mode — no fake HealthKit sessions.

`LWPlaybackManager` now mirrors engine state into the existing
`LCWPlaybackSnapshot` shape (`playbackMode: .independent`,
`sourceDeviceName: "This Apple Watch"`), so every screen — Now Playing, Home,
Queue, track rows — keeps working unchanged. Companion snapshots and queue
snapshots are ignored while a local session is active; transport commands
route to the engine when independent and to the iPhone otherwise.

**Play resolution**: `LWAppCoordinator.localResolver` maps songID →
`WSEWatchAudioDownload` (verified on disk via `store.audioFileURL`) +
library metadata, using O(1) lookup tables rebuilt on library/audio changes.
Taps try local playback first (`playSong`, `playPlaylist`, `playCollection`,
`playLocalQueue`); only songs with no downloaded file fall back to companion
commands. Queue context is preserved (playlist/album/artist/queue order).
Favorites toggled during local playback go through `engine.setFavorite`
(WSE mutation → iOS sync) with a short-lived UI override so the heart doesn't
flicker before sync lands. Tracks the watch plays locally are recorded via
`engine.recordPlay` → `.historyUpdated` mutation carrying only the new
record; the iPhone merges it into `Library` at the original timestamp,
rebuilds the authoritative `recentlyPlayed` list, and returns the merged
list in the journal delta so both replicas converge (the same 10-minute
same-song window as `LibraryStore.recordPlay` applies). The Digital Crown
drives system volume during local playback; the companion volume control
only appears in companion mode.

DJ cannot run on the watch (selection/intelligence lives on iPhone): the DJ
toggle is disabled during independent playback with an explicit explanation
rather than silently redirecting audio.

## AX DJ → DJ

All user-visible "AX DJ" strings renamed to "DJ" (view title, header, home
tile). Internal `AX` engine identifiers unchanged.

## UI

The app already used native `NavigationStack` + paged `TabView` + carousel
lists. This pass: artwork-derived gradient Now Playing background (existing
`LWArtworkStore` color extraction), "On this Apple Watch" remote-state
banner, queue footer reflecting the real playback device, per-row
accessibility hints that say where playback will happen, and the DJ
unavailable state. Dynamic backgrounds use the cached 6×6 dominant-color
extraction — no full-resolution decode per frame.

Haptics: `LWHaptics` covers per-control taps plus meaningful events —
pairing success, sync completion, audio-download completion and favorite
toggles (transition-detected in `LWAppCoordinator`/`LWPlaybackManager`,
seeded once so existing downloads don't fire at launch).

System integration: `MPNowPlayingInfoCenter` + remote commands are wired
in `WPEPlaybackEngine` (lock-screen/Wrist Detection controls, Bluetooth
route changes). App Intents/Siri phrases, WidgetKit complications and
Smart Stack widgets were evaluated and intentionally not added: watchOS
music apps get system Now Playing for free through the audio session,
and the watch app is a companion surface — Siri/Intents would add
surface area without a user-facing capability the iOS app doesn't
already own. Revisit if a concrete watch-only intent (e.g. "play my
watch downloads") is requested.

## Diagnostics

- Watch: `LWDiagnosticsView` (DEBUG) — connection, pairing, sync phase,
  storage report, per-stage timings (`WSETimingSample`), sanitized
  `exportedDiagnostics()`.
- iOS: `performance.record(stage:)` now distinguishes `snapshotMaterialize`
  (precomputed hit) from `snapshotBuild` (full build); snapshot cache
  hit/miss/failure counters in `WSEPrecomputedSnapshotManager.diagnostics`.
- Storage decisions record raw samples (`statfs.systemFreeSize`,
  `url.volumeAvailableCapacity`, …) via `WSEStorageSample`.

## Migration & compatibility

- Existing pairs keep working: capability re-negotiation on `hello` adds
  `supportsInlineSnapshots` without re-pairing; legacy LCW playback channel
  remains for companion mode.
- `WSEWatchState`/models decode additively; no persisted model changed
  non-additively.
- watchOS 9.0 deployment target unchanged; post-10 tab-style APIs are
  availability-gated.

## Benchmarks

`SnapshotBenchmarks.testSnapshotPipelineBenchmarks` (WatchSyncEngine test
target, macOS host) measures the codec stages that dominate bootstrap.
Synthetic libraries with realistic metadata, ~4 playlists per 100 songs,
10% favorites, deduplicated album/artist lists and 100 history records:

| Songs | JSON | LZFSE | Encode | Compress | Build | Decode+normalize |
|------:|-----:|------:|-------:|---------:|------:|-----------------:|
| 100   | 43 KB  | 4 KB   | 0.8 ms | 0.2 ms | 1.5 ms | 1.6 ms |
| 500   | 188 KB | 16 KB  | 2.7 ms | 0.8 ms | 5.1 ms | 6.0 ms |
| 1,000 | 362 KB | 31 KB  | 5.5 ms | 1.6 ms | 9.1 ms | 9.7 ms |
| 2,500 | 888 KB | 74 KB  | 13.1 ms| 3.7 ms | 20.1 ms| 21.7 ms|
| 5,000 | 1.8 MB | 142 KB | 25.5 ms| 7.7 ms | 39.5 ms| 41.2 ms|
| 10,000| 3.5 MB | 285 KB | 51.2 ms| 14.7 ms| 77.1 ms| 81.2 ms|

Takeaways: payloads stay small (10k songs ≈ 285 KB compressed; libraries
up to roughly 9k songs fit the 256 KB `inlineSnapshotThresholdBytes` and
go over interactive `sendMessageData`, larger ones use `transferFile`),
codec cost is tens of
milliseconds even at 10k, and LZFSE saves ~92% versus JSON. On Watch SE
the decode path will be several times slower than these macOS numbers but
remains sub-second; the sub-5s bootstrap budget is therefore dominated by
WCSession scheduling, not serialization. These are codec benchmarks, not
device bootstrap measurements — real-device timings must come from the
Diagnostics screen on hardware.

## Testing & limitations

Verified: `ListenifyWatch` scheme builds for watchOS Simulator;
`OpenTune` scheme builds and signs for the paired iPhone
(`00008150-001A39AE2293401C`) and installs via `devicectl`.

Not verified here (no physical Apple Watch / no watchOS device in this
environment): real-device bootstrap timings, inline-snapshot delivery on
hardware, background audio with wrist down, Bluetooth route behavior, and
cellular playback (watch models without cellular rely on Wi-Fi/LAN or
downloads). Streaming from providers remains iPhone-resolved — the watch
plays downloaded audio only; non-downloaded taps still remote-control the
iPhone by design. The sub-5-second bootstrap target depends on
`transferFile` scheduling for large libraries; the inline path removes that
latency for small snapshots, and timings in Diagnostics will show the real
numbers on device.
