# Listenify watchOS — Critical Synchronization Failure Hotfix

Report for the P0 pairing-loop failure: *"461 KB needed, Zero KB free."* and
*"Part of the library snapshot is missing."* repeating indefinitely after
entering the six-digit pairing code.

## 1. Where the errors come from

Both strings are produced **on the Apple Watch**, inside the shared sync
engine, and surfaced through `WSEWatchEngine.fail(...)`:

| Message | Source | File |
|---|---|---|
| `"… needed, … free."` | `WSEError.insufficientStorage` / `WSEWatchProcessingError.insufficientStorage` | `WatchIntegration/Sources/WatchSyncEngine/WSEError.swift:96`, `ListenifyWatch/Core/WatchSyncEngine/WSEWatchProcessing.swift:40` |
| `"Part of the library snapshot is missing."` | `WSEError.snapshotSegmentMissing` | `WSEError.swift:92`, thrown at `WSESnapshot.swift:338` and `WSEWatchProcessing.swift:78,85` |

Execution path:

1. iPhone `WSEEngineCoordinator.reconcileFromWatch()` runs every time the
   watch posts a `stateReport`. When the watch revision is behind and the
   change journal cannot serve the gap, it called `startBootstrap(reason:
   "reconcile")` — **unconditionally, on every report**.
2. Each `startBootstrap` mints a **new `snapshotID`** and, once prepared,
   sends a new `snapshotManifest` plus segment files.
3. On the watch, `processSnapshotSegment` / `handleSnapshotManifest` treat a
   different `snapshotID` as a replacement: `cleanupSnapshotFiles()` deletes
   every received segment file and `state.snapshotProgress` is reset
   (`WSEWatchEngine.swift` ~971, ~755).
4. The watch was still assembling (or awaiting) the previous snapshotID, so
   assembly fails with `snapshotSegmentMissing` → failure receipt +
   `stateReport` → iPhone reconciles again → new snapshotID → repeat forever.
5. The same churn also explains the storage error surfacing repeatedly:
   partial segment files were deleted and re-downloaded each cycle, and any
   capacity reading taken while the incoming directory was being rewritten
   could legitimately report very low free space; the pre-fix code also
   formatted `availableBytes ?? 0` as `"0 KB"` in user-facing text.

**Does one error cause the other?** Indirectly, yes. The reconcile loop is
the root cause; the missing-segment failure is its direct symptom, and the
repeated partial transfers plus the `?? 0` formatting produced the
"Zero KB free" presentation. Storage capacity itself was not the defect —
the watch had free space.

## 2. Infinite-loop elimination (implemented)

A single authoritative recovery path now exists in
`WSEEngineCoordinator` — no new engine, no new retry layer:

- **`snapshotTransferInFlight()`** (`WSEEngineCoordinator.swift` ~784): true
  while a bootstrap build is running (`bootstrapInFlight`, covering the
  window before queue tasks exist) **or** any `.snapshot`/`.snapshotSegment`
  task is `pending`/`queued`/`transferring`/`awaitingAck`. Reconcile now
  waits (`awaitingAcknowledgment`) instead of starting a second bootstrap.
- **`snapshotFailureStreak`** persisted in `WSEPersistedState`
  (`WSEStore.swift` ~244, additive `decodeIfPresent`): incremented on every
  failed snapshot receipt and on terminal transport failure
  (`markTaskFailed`), reset on successful import and on explicit **Sync
  Now**. After `maximumSnapshotFailureStreak = 3` consecutive failures,
  reconcile stops re-bootstrapping and the sync status stays in a
  recoverable `.failed` state with an honest message until the user acts.
- **Dedup on the watch**: `WSEWatchEngine.fail` ignores an identical
  consecutive failure while already `.failed`, so the UI cannot re-alert on
  every retry cycle.
- Existing bounds retained: `WSERetryPolicy` max 6 transport attempts, watch
  `retryCount <= 3` full-snapshot requests, journal-based delta serving.

Pairing itself is untouched — a failed sync never revokes the pairing.

## 3. Storage validation repair

Already-landed `WSEStorageCapacityManager`
(`WatchIntegration/Sources/WatchSyncEngine/WSEStorageCapacity.swift`) probes
the **destination directory's** filesystem via
`FileManager.attributesOfFileSystem(forPath:)` (`statfs`) plus
`URLResourceValues` capacity keys (`volumeAvailableCapacityForImportantUsage`
is `#if !os(watchOS)` — unavailable on watchOS 9). Zero/missing readings
produce `availableBytes == nil` + `isReliable == false`, never `0`.

This hotfix additionally:

- `WSEWatchEngine.importPolicy()` passes `availableBytesReliable` into
  `WSESnapshotImportPolicy`; `validateManifest` only throws
  `insufficientStorage` when capacity was actually measured
  (`WSESnapshot.swift:276`). Unknown capacity proceeds to bounded writes and
  real `ENOSPC` still errors accurately.
- Removed the last user-facing `?? 0` formatting: both snapshot-import
  failure paths now print `"an unknown amount of free"` instead of
  `"0 KB free"` when capacity is unknown
  (`WSEWatchEngine.swift` ~898, ~1123).
- Audio path already enforced this: `storeAudio` only pre-checks storage
  when `capacityReliable`, otherwise enforces Listenify's own quota and lets
  the write report `ENOSPC` (`WSEWatchProcessing.swift:193-206`).

## 4. Storage diagnostics added

`runAssembly` now logs, before import
(`WSEWatchEngine.swift` ~1034, category `storage` / event `importCheck`):

- measured `availableBytes` (`"unknown"` when nil) and `isReliable`
- `requiredUncompressed`, `compressed`, and `receivedCount/segmentCount`

This lands in the watch event log alongside the existing `bootstrap`
timings, so the Diagnostics export shows exactly what the validator saw.

## 5. Incoming file handling — audited, already correct

`WSEWatchSession.WSEWatchIncomingBox.accept`
(`WSEWatchSession.swift:87`) **synchronously** `moveItem`s the
`WCSessionFile` into `Application Support/…/incoming/` and writes a `.meta.json`
sidecar *before the delegate callback returns* — no async access to the
system temp file. `pendingRecords()` replays sidecars after relaunch, and
`isFileAlreadyProcessed` skips records whose `(segmentIndex, transferID)`
is already in `snapshotProgress`, so a replayed segment is never
double-processed or deleted while still referenced. Verified: no change
needed.

## 6. Segmentation / assembly — audited, hardened by the loop fix

- Segments carry `snapshotID`, `segmentIndex`, `segmentCount`, per-segment
  SHA-256 (`segmentChecksum`), payload size and schema/protocol versions in
  `WSESnapshotManifest`; whole-snapshot checksum verified at assemble.
- `processSnapshotSegment` accepts out-of-order parts (`received` dict),
  deduplicates by index, persists each segment + sidecar, and only calls
  `runAssembly` when `progress.isComplete` — a partial snapshot is a waiting
  state, never a fatal error by itself.
- `assembleAndCommit` re-validates every segment (size + checksum + policy)
  and commits through `WSETransactionManager` staging — the previous library
  file is untouched until commit succeeds.
- The reported missing-segment failure was caused by the iOS reconcile loop
  replacing `snapshotID` mid-assembly (§1), now bounded by §2. A genuinely
  lost segment file still produces one bounded failure → watch requests a
  full snapshot (≤3) → iOS streak cap (3) → recoverable `.failed`.

Payload size: measured benchmarks (`SnapshotBenchmarks`, host):
10 000 songs → 3 521 KB JSON → **285 KB LZFSE** compressed, decode ≈ 80 ms.
The reported "461 KB" figure is the *uncompressed* library size class for a
few-thousand-song library; compressed transfer is ~8–10× smaller. Segmentation
(`WSEConstants.snapshotSegmentBytes`) plus the inline `sendMessageData` fast
path for small snapshots both remain; reliability takes precedence over
single-message delivery.

## 7. State machine / acknowledgment / cleanup

- iOS acknowledges only on a `.complete` **import** receipt
  (`handleSnapshotReceipt`); `store.removeSnapshotFiles(snapshotID:)` runs
  only there — transport delivery never deletes the source early, and failed
  imports keep files for the bounded retry.
- Watch sends a failed receipt + `stateReport` on import failure; success
  sends the full receipt with `importedRevision`/counts before
  `setSyncState(.synchronized)`.
- `bootstrapInFlight` + queue-state inspection guarantee one active
  bootstrap per paired device; `finishPreparingSnapshot` cancels and
  deletes files of superseded snapshotIDs; `activeSnapshotID` guards
  stale build completions; `bootstrapInFlight`/`activeSnapshotID` reset on
  unpair.

## 8. Test results

- `swift test` in `OpenTune/WatchIntegration`: **26 WatchSyncEngine tests +
  26 WatchIntegration tests, 0 failures** (includes snapshot codec
  benchmarks and the `historyUpdated` mutation regression test).
- `xcodebuild -scheme ListenifyWatch -destination 'generic/platform=watchOS
  Simulator' build`: **BUILD SUCCEEDED** (watchOS 9 deployment target).
- `xcodebuild -scheme OpenTune -destination 'id=00008150-…' build`:
  device build incl. embedded watch app — see delivery notes.
- Manual on-device pairing/sync verification requires the physical watch;
  the Diagnostics event log now records `storage/importCheck` and
  `bootstrap/*` stages to confirm the loop is gone in the field.

## 9. Field evidence (post-install forensics)

Crash logs and persisted engine state pulled from both devices via
`devicectl ... --domain-type systemCrashLogs` and `appDataContainer`:

- **iPhone `.ips`**: `OpenTune.cpu_resource_fatal-2026-12-28-142440.ips` —
  the app was killed after **48 s at ~99 % CPU** while non-frontmost. The
  iOS `eventLog` shows why: at 22:24:18Z a failed snapshot receipt was
  followed *one second later* by `sync replacementSnapshot` → a brand-new
  bootstrap → another failure → repeat. Each cycle re-encoded, recompressed
  and rewrote the whole snapshot — exactly the reconcile loop fixed in §2.
- **Watch `state.json` eventLog** (new build): `storage/importCheck`
  recorded `available=unknown reliable=false` — the watch's capacity APIs
  genuinely return nothing, confirming the "Zero KB" text came from the
  pre-fix `?? 0` path, not a full disk. The same log then shows a first
  import failing with **`accountMismatch`** ("This Apple Watch belongs to
  another Listenify account.") followed by a second failing
  `snapshotSegmentMissing` — the latter caused by the still-running old
  iOS build replacing the snapshotID mid-assembly.
- **Root cause of `accountMismatch`**: the coordinator stamped sync
  payloads with the *live* account-derived `accountScope`. If the
  signed-in account resolves or changes after pairing (async account
  load, sign-in/out), snapshots and envelopes carry a scope the watch
  never approved, and every import fails validation permanently.

## 10. Additional fixes (this revision)

- **`setAccountID` pins the sync scope to the paired credential**
  (`WSEEngineCoordinator.swift` ~147): once `pairing.credential` exists,
  `accountScope` used for snapshots, journal diffs, mutation contexts and
  envelopes is `credential.accountScope` — the scope the watch approved.
  The pairing manager still tracks the live account scope for future
  pairings, so unpair → re-pair picks up account changes normally.
- **Reconcile no longer persists on every watch report while a transfer
  is in flight** — `updateState` writes the full ~1 MB state file, and
  the watch reports state often; the in-flight branch now only writes
  when the state actually changes.

## 11. Files changed

- `OpenTune/OpenTune/WatchSync/WSEEngineCoordinator.swift` — in-flight
  guard, persisted failure streak, streak reset/increment points,
  `bootstrapInFlight` lifecycle, paired-scope pinning in `setAccountID`,
  persist throttle in the in-flight reconcile branch.
- `OpenTune/OpenTune/WatchSync/WSEStore.swift` — `snapshotFailureStreak`
  persisted field (additive decode).
- `OpenTune/ListenifyWatch/Core/WatchSyncEngine/WSEWatchEngine.swift` —
  `fail()` dedup, `storage/importCheck` diagnostics, unknown-capacity-safe
  error text (2 sites).

No new synchronization engine or retry layer was added; the existing
transfer queue, journal, delta engine and transaction manager are reused.

## 12. Field evidence round 2 — the real delivery blocker (3:16 PM window)

Fresh pulls after the user re-paired at 2026-12-28T23:15:17Z (3:15 PM local)
and watched the sync stall/crash at ~3:16 PM:

- **Watch `state.json`**: `syncStatus.state = transferringSnapshot`,
  `snapshotProgress.received = {}` — the watch received the manifest
  (snapshotID `19FD2238…`, 1 segment, 98,730 B compressed / 460,801 B
  uncompressed, 1,116 songs) at 23:15:41Z and then waited forever. No
  failure, no retry — a partial transfer is a waiting state by design.
- **No `.ips` on either device** for the window (latest iPhone report is
  the pre-fix 14:24 cpu_resource kill; the watch produced none). The
  perceived "crash" is the sync wedging with no path forward.
- **iPhone `com.apple.watchconnectivity/…/FileTransfers/`**: **3,263
  file-transfer records, every one stuck in `transferring`**, all
  `kind=audio:<videoID>` pointing at `Application Support/OpenTune/
  Downloads/*.m4a`, queued 2026-12-27 ~22:44. WCSession delivers files in
  strict FIFO order, so the ~96 KB snapshot file transfer was parked
  behind ~13 GB of audio that can never drain in reasonable time.

### Root cause

Two cooperating defects:

1. `enqueueOfflineAudioIfNeeded` + the pump had already queued the entire
   offline audio library as individual `WCSession.transferFile` calls.
   Nothing ever cancelled or reordered them; the system queue only grows.
2. The snapshot fast path (`sendMessageData` inline blob) only engages
   when `session.isReachable` is true at send time; otherwise the file
   fallback went to the **tail** of the clogged FIFO — behind every audio
   file — so the watch never received segment 0.

A secondary defect made recovery impossible: `.snapshotRequest(full:)`
called `rebuildWatchLibrary()` unconditionally, minting a new snapshotID
and wiping the watch's in-flight assembly on every request — the same
class of loop fixed for reconcile in the previous revision, still open
on the request path.

## 13. Fixes (this revision)

- **`WSESessionManager.cancelFileTransfers(where:)`** — cancels queued
  `WCSessionFileTransfer`s selected by (transferID, kind) metadata and
  returns the cancelled IDs.
- **Stale-transfer pruning** (`reconcileOutstandingOnLaunch`): any
  outstanding file transfer whose transferID is not owned by a live queue
  task is cancelled — clears the 3,263-transfer backlog on next launch.
- **`prioritizeSnapshotTransfers()`** — while any snapshot task is
  pending/queued/transferring/awaitingAck, all outstanding non-snapshot
  file transfers are cancelled and their tasks reset to `.pending` so they
  re-queue after the snapshot lands. Called from `pumpQueue` (when a
  snapshot task is ready) and launch reconcile (covers a snapshot already
  wedged `.transferring` mid-FIFO).
- **`inFlightSnapshotMatchesCurrentLibrary()` +
  `resendInFlightSnapshotManifest()`** — `.snapshotRequest(full:)` now
  reuses an in-flight snapshot built from the current revision: re-sends
  the manifest envelope (segment-0 manifest == prototype) and re-pumps
  instead of restarting assembly. A genuinely changed library still
  rebuilds.
- **Stuck-transfer timeout** — a snapshot task sitting `.transferring`
  for >60 s with no receipt is treated as wedged: its WCSession transfer
  is cancelled, the task is re-queued with the existing bounded backoff,
  and terminal failure still counts toward `snapshotFailureStreak`.
- **Malformed inline recovery (watch)** — an undecodable
  `sendMessageData` blob previously vanished silently. It now reports
  `inline-malformed` → bounded `snapshotRequest(full:)` (≤3, then a
  terminal error) instead of an infinite wait.
- **Transfer concurrency** — audio in-flight 1→2, artwork 2→3. WCSession
  remains the bottleneck for bulk audio; the snapshot no longer queues
  behind it.

## 14. Verification

- `ListenifyWatch` scheme (watchOS Simulator): BUILD SUCCEEDED.
- `OpenTune` device build for `00008150-001A39AE2293401C`: see delivery.
- Field check: after install, watch Diagnostics `bootstrap/*` should show
  one manifest → one import → one ack; iOS log `transfer
  prunedStaleFileTransfers` should record the backlog cleanup.

## 15. Honest limitation

WCSession file transfer is the only bulk-audio transport available to a
watchOS companion app. The full offline audio library (hundreds of MB to
GBs) cannot move "fast" — it trickles in the background after the
~100 KB metadata snapshot completes in seconds. The snapshot is what
makes the watch usable; audio continues in order of the queue. A
pull-on-demand model would be the next architectural step if instant
full-library audio is required.
