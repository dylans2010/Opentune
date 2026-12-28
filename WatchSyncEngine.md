# WatchSyncEngine (WSE) 2.0

WatchSyncEngine replaces the old LCW music-sync stack on both the iPhone app and
the Listenify watch app. It keeps the six-digit pairing flow, sends the library
once as a compressed snapshot, then syncs changes as small deltas in both
directions. All sync state is persisted and recovers after a restart.

## Layout

- Shared core: `OpenTune/WatchIntegration/Sources/WatchSyncEngine/`
  (Foundation, CryptoKit and Compression only). It is compiled into both apps
  and into the SwiftPM package in `OpenTune/WatchIntegration`.
- Tests: `OpenTune/WatchIntegration/Tests/WatchSyncEngineTests/`.
- iPhone layer: `OpenTune/OpenTune/WatchSync/` (store, session manager,
  execution coordinator, pairing manager, artwork manager, library bridge,
  engine coordinator). `WSEProtocol.md` is the wire contract.
- Watch layer: `OpenTune/ListenifyWatch/Core/WatchSyncEngine/` (session, store,
  processing, engine) and the SwiftUI screens in `ListenifyWatch`.
- UI on iPhone: `OpenTune/OpenTune/WatchConnect/` (pairing, device management,
  diagnostics).

## How sync works

- **Authority.** The iPhone owns the authoritative library and a revision
  counter. Every library change is written to `WSEChangeJournal`. The watch is
  a replica and sends mutations back as `WSEMutationBatch` messages. The iPhone
  applies valid mutations to the real `Library` (favorites and playlist edits)
  and answers with `WSEMutationAck` / receipts.
- **Pairing.** The iPhone creates a six-digit code. The watch sends a
  `.pairingResponse`. The iPhone checks the code (single use, expiry, attempt
  limit) and answers with `.pairingApproved`, a legacy LCW authorization grant
  and a settings update. The old LCW pairing record is migrated when it is still
  valid for the same account scope; otherwise pairing is required again.
- **Bootstrap.** The iPhone builds a compressed library snapshot (LZFSE, with
  LZ4 and zlib available), splits large snapshots into segments, validates each
  segment and transfers the files with metadata. The watch stages segments
  atomically, verifies checksums, imports into its store and commits. Interrupted
  imports recover from the staged files. Progress comes only from real transfer
  and import counts.
- **Incremental sync.** After bootstrap, the iPhone sends deltas computed by
  `WSEDeltaEngine` from the journal. The watch applies them and replies with
  state reports, acknowledgments or receipts. A gap or a revision mismatch
  triggers a new bootstrap instead of guessing.
- **Mutations and conflicts.** Watch edits carry a base revision. The engine
  detects conflicts with tombstones and newer revisions and either merges,
  rejects with a reason, or requests a snapshot.
- **Playback.** Watch playback controls travel over the legacy LCW channel
  (`playbackRequest`, `playbackCommand`, `queueCommand`). The iPhone answers
  with timestamped `playbackSnapshot` and `queueSnapshot` messages built from
  the real `Player`, and pushes new snapshots when playback state changes.
  Artwork uses the LCW artwork request/response path with a bounded cache.
- **Transfer queue.** `WSETransferQueue` deduplicates transfers, persists
  pending work, retries with backoff, and tracks acknowledgments and progress.
- **Diagnostics.** `WSEDiagnostics` records real stage timings, a bounded event
  log and a health report. The iPhone Watch diagnostics screen exports a
  sanitized report with no tokens, URLs or personal data.

## Background execution

- On watchOS 9+, `WKWatchConnectivityRefreshBackgroundTask` is completed only
  after the engine finishes the work that woke it. The watch app declares no
  extended runtime session and no `self-care` background mode.
- The iPhone keeps its idle timer disabled only while a foreground transfer is
  active, and releases it when sync stops or the app leaves the foreground.
- Heavy work (snapshot build, compression, import, artwork) runs on demand and
  is throttled by power and thermal state through the execution coordinator.

## Compatibility

- Shared core uses Foundation, CryptoKit and Compression only.
- Watch deployment target remains watchOS 9.0; iPhone target remains iOS 18.0.
- Swift 6 language mode; build is warning-free for the changed code.
- Wire protocol version 2, schema 1. Legacy LCW models stay for playback,
  authorization and artwork compatibility.

## Known limits

- No physical Apple Watch was connected during this work. Pairing, snapshot
  transfer, deltas, mutations, watch playback, artwork and background wakeups
  were compiled but not tested on watch hardware.
- Independent playback on the watch stays unavailable; playback is companion
  playback through the iPhone.
- Radio station, watch volume and queue reorder/remove commands are received
  but not applied on the iPhone in this version.

## Verification

- Tests were not run in this session. The shared test target exists at
  `OpenTune/WatchIntegration/Tests/WatchSyncEngineTests/`
  (`swift test --filter WatchSyncEngineTests`).
- iOS simulator build passed and embeds `ListenifyWatch.app`.
- watchOS simulator build passed.
- Device build passed and the app was installed on Dylan's iPhone. The watch
  app is embedded in the iPhone app bundle. Watch installation and hardware
  behaviour were not verified because the Watch could not be reached.
