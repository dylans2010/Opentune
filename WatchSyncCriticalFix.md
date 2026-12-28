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

## 9. Files changed

- `OpenTune/OpenTune/WatchSync/WSEEngineCoordinator.swift` — in-flight
  guard, persisted failure streak, streak reset/increment points,
  `bootstrapInFlight` lifecycle.
- `OpenTune/OpenTune/WatchSync/WSEStore.swift` — `snapshotFailureStreak`
  persisted field (additive decode).
- `OpenTune/ListenifyWatch/Core/WatchSyncEngine/WSEWatchEngine.swift` —
  `fail()` dedup, `storage/importCheck` diagnostics, unknown-capacity-safe
  error text (2 sites).

No new synchronization engine or retry layer was added; the existing
transfer queue, journal, delta engine and transaction manager are reused.
