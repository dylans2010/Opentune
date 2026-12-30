# Watch Library Replication Engine — Architecture

**Subsystem name:** WatchLibraryReplicationEngine
**Prefix:** `WLRE`
**Minimum targets:** iOS 18 app (`OpenTune`), watchOS 9 app (`ListenifyWatch`), Swift 6 language mode, strict concurrency.

`WatchLibraryReplicationEngine` replaces the old iPhone→watch audio queue with a durable, recoverable, independently verified replication system. The iPhone and the watch are treated as two independently executing nodes of an eventually consistent protocol. Both nodes can be suspended, restarted, disconnected or updated at any time. Nothing relies on both apps being open, both devices being reachable, message ordering, exactly-once delivery, or a transfer callback meaning a file is playable.

Companion documents: [Protocol](WatchLibraryReplicationProtocol.md), [Database](WatchLibraryReplicationDatabase.md), [Background execution](WatchLibraryBackgroundExecution.md), [Offline playback](WatchLibraryOfflinePlayback.md), [Recovery](WatchLibraryRecoveryGuide.md), [Testing](WatchLibraryReplicationTesting.md), [Audit](WatchLibraryReplicationAudit.md), [Implementation report](WatchLibraryReplicationImplementationReport.md).

---

## 1. Source layout

| Path | Role |
|---|---|
| `OpenTune/WatchIntegration/Sources/WatchLibraryReplication/` | Shared core compiled into both apps and into the SwiftPM test target `WatchLibraryReplication` |
| `…/WLREProtocol.swift` | Constants, message kinds, envelope + validation, identifiers, enums, failure categories, receipt/inventory/report/manifest/ledger/event types, codec, digests, storage math |
| `…/WLREPersistentStore.swift` | SQLite store (schema, migrations, CRUD, transactions) |
| `…/WLREManifest.swift` | Asset identity, dedup, manifest digests, streaming builder, assembler/validator, wire helpers |
| `…/WLREPlanning.swift` | Enumeration guard, session state machine, reconciliation/completion barrier, retry policy, storage planner, adaptive window, single-flight gate |
| `…/WLREOffline.swift` | Playback source enum, availability index, offline resolver, playback validator, playback asset lease manager |
| `…/WLREEvents.swift` | Event names, metrics, health monitor, diagnostics snapshot/engine |
| `…/WLRETransport.swift` | `WLRETransport` protocol, envelope codec (userInfo/file metadata), failure classifier |
| `…/WLREStaging.swift` | Filesystem layout, incoming journal entry, synchronous incoming stager |
| `…/WLREPayloads.swift` | Commit report, completion receipt, page/inventory requests, control message/report, failure report, announcement |
| `OpenTune/OpenTune/WatchSync/WLRECoordinator.swift` | `@Observable` UI-facing coordinator, preferences, triggers, `downloadingLibraryOnWatch()`, background scheduler |
| `…/WLREReplicationEngine.swift` | `@MainActor` engine: reconcile, recovery, preparation, transport jobs, adaptive window, storage reservations, completion barrier, controls, progress snapshot |
| `…/WLREReplicationEngine+Inbound.swift` | Receipts, inventory pages/digest, commit report, storage report, page requests, control reports, completion receipt, transport completion callbacks |
| `…/WLRELibraryHost.swift` | Conformance to `WLRELibraryHost`: complete library enumeration, record construction, asset identity, local source resolution, remote preparation via existing download manager |
| `…/WLREWatchConnectivityTransport.swift` | `WLRETransport` client backed by the one authoritative `WSESessionManager` |
| `OpenTune/OpenTune/WatchConnect/WLRELibraryDownloadsView.swift` | “Library Downloads” section, storage management, download details, DEBUG diagnostics |
| `OpenTune/ListenifyWatch/Core/WatchSyncEngine/WLREWatchReceiver.swift` | Main-actor watch receiver: validation, manifest root/pages, commit, inventory, storage, completion, controls, playback queries |
| `…/WLREWatchReceiver+Assets.swift` | Synchronous intake handling, durable verification jobs, incremental SHA-256, AVFoundation playability, atomic install, verification of installed assets, removal, pruning, offline index, independent library projection, launch recovery |

Edited integration points: `WSESessionManager.swift`, `WSEEngineCoordinator.swift`, `LCWWatchIntegration.swift`, `LCWDeviceManagementView.swift`, `WSEWatchSession.swift`, `LWAppCoordinator.swift`, `LWModels.swift` (`LWLibraryStore.applyReplicatedLibrary`). Build configuration: `OpenTune/project.yml`, `OpenTune/OpenTune.xcodeproj/project.pbxproj`, `OpenTune/OpenTune/Info.plist`, `OpenTune/WatchIntegration/Package.swift`.

---

## 2. Component map (spec §5 → implementation)

The specification lists proposed responsibility boundaries. Every responsibility below is implemented by a real type; closely related pure helpers are grouped into cohesive files instead of empty one-method classes.

### Core orchestration

| Responsibility | Implementation |
|---|---|
| `WLRECoordinator` | `WLRECoordinator` (`@MainActor`, `@Observable`, singleton `.shared`): lifecycle, preferences per account+device, coalesced triggers, single-flight reconciliation, retry scheduling, problem track list, diagnostics |
| `WLREReplicationEngine` | `WLREReplicationEngine` (`@MainActor`): one reconciliation pass, preparation, transport, reservations, barrier, controls |
| Session / registry / configuration | `WLREPersistedSession`, `replicationSessionID`, `WLREFilesystemLayout`, `WLREPersistedStore` session row; per-account engine instances configured by `configureEngine(accountScope:deviceID:)` |
| State machine | `WLRESessionStateMachine`, `WLRESessionState`, `WLRESessionEvent`, persisted as `session.state.changed` events |
| Execution control / lifecycle | `WLRECoordinator` lifecycle hooks (launch, foreground/background, pairing complete, account change, connection changes) and `WLREBackgroundScheduler` |
| Reconciliation | `WLREReplicationEngine.reconcile` + `WLREReconciliationEngine` (inventory digest, missing assets, ledger repair, completion barrier) |
| Recovery | `recoverOnLaunch` paths in engine and `WLREWatchReceiver`, `recovery_operations` table, see Recovery guide |
| Single flight | `WLRESingleFlightGate` + coordinator gate (`pendingTrigger`, `currentTrigger`) |

### Library discovery

`WLRELibraryEnumerator` / cursor / snapshot builder / revision manager / change observer / dependency graph / completeness validator / playlist resolver are implemented in `WLRELibraryHost.swift` on `WLRECoordinator` and `WLREManifestBuilder`:

- `enumerateLibrary(accountID:deviceID:)` gathers every authoritative source (`Library.allLibrarySongs`, `liked`, `savedSongs`, `importedTracks`, all playlist songs, `downloads`, `recent`, saved entities) deduplicated by canonical track id (`gatherSongs(from:)`).
- Records are built off the main actor (`Task.detached` → `buildRecords(from:)`) as a dependency graph of track, audio-asset, playlist, playlist-entry, favorite, album and artist entities.
- `WLREEnumerationGuard` detects repeated cursors, missing cursors, invalid cursors and four consecutive empty pages with new cursors (no progress); `WLRELibraryEnumerationPage` is the cursor page type. The current host returns one complete, audited page; the guard and page type are ready for multi-source streaming enumeration without changing the protocol.
- `WLRELibraryCompletenessValidator` role: `enumerateLibrary` returns `complete` only after all sources succeeded; failures throw and abort the manifest build for that pass, leaving desired state untouched. The manifest revision fingerprint (`WLREReplicationEngine.Keys.fingerprint`) changes only when the enumerated record set changes, so renames of playlists that do not alter records still produce a new revision when records change, and pure metadata-only changes do not re-transfer audio.
- Library change triggers (`WLRECoordinator.subscribe(to:)`) observe the library's published state and coalesce rapid mutations with a debounce (`scheduleLibraryMutationCheck`) instead of building a manifest per mutation.

### Asset management

- Identity: `WLREAssetIdentityResolver`, `WLREAssetIdentity`, `WLREAssetDeduplicationEngine`.
- Eligibility: `WLREAssetEligibility` + `buildRecords` classification (local/remote/temporary).
- Preparation: `WLREReplicationEngine` preparation pipeline using `WLRELibraryHost.resolveLocalSource` (verified existence, size, format, incremental SHA-256) and `requestRemoteDownload` / `preparationJobState` (existing `Library.download`, `DownloadProgressObserver`). Preparation runs off the main actor; bounded staging in `Application Support/OpenTune/WatchReplication/Accounts/<account>/…/Staging` with reuse of existing permanent iPhone downloads where possible (the source is read, hashed, and transferred from its existing URL; a staging copy is made only when the source is not already a stable permanent file).
- Integrity: `WLREDigest.sha256Hex(ofFileAt:)` (incremental CryptoKit SHA-256, bounded memory), `WLREOfflinePlaybackValidator`, watch `AVURLAsset.load(.isPlayable)`.
- Versions: `WLREDesiredAsset.assetVersion`, ledger `assetVersion`, content-addressed permanent files.

### Transport

- `WLRETransport` protocol (`sendUserInfo`, `sendFile`, `sendApplicationContext`, `outstandingOperationIDs`, `cancelFileTransfers`).
- `WLREWatchConnectivityTransport` (production) → `WSESessionManager` methods: `sendWLREUserInfo`, `transferWLREFile(at:metadata:operationID:)`, `updateWLREApplicationContext`, `outstandingWLREOperationIDs`, `cancelWLREFileTransfers(operationIDs:)`, `outstandingWLREFileTransferCount`, `outstandingWLREUserInfoTransferCount`, `hasContentPending`.
- `WLREEnvelopeCodec` (wire dictionaries/metadata), `WLREFailureClassifier`.
- `transport_jobs`, `transport_attempts`, `transport_receipts` tables, `WLREAdaptiveTransferWindow`, `WLREStorageReservationPlanner`, job pump with dedup key and persisted reconciliation-needed marker.
- The watch→iPhone direction uses `WSEWatchSessionManager.sendWLREUserInfo(_:)` (durable `transferUserInfo`, outbox while the session activates, simulator link in DEBUG simulator builds only).

### Manifest protocol

`WLREManifestRoot`, `WLREManifestPage`, `WLREManifestPageReference`, `WLREManifestBuilder`, `WLREManifestAssembler`, `WLREManifestDigest`, `WLREManifestValidationError`, `WLREManifestWire`. See Protocol doc §4.

### Persistent storage

`WLREPersistentStore` holds all tables listed in the Database doc. Specialized roles (transfer database, asset database, receipt database, recovery journal, storage manager/reservations, staging store, permanent asset store, integrity auditor) are implemented as typed methods and record structs on/around this single transactional store: `saveTransportJob`, `recordTransportAttempt`, `insertReceipt`, `fetchReceipts`, `saveLedger`, `upsertInventoryEntry`, `replaceInventory`, `saveAssetStorageRecord`, `saveVerificationJob`, `createReservation`, `expireReservations`, `recordRecovery`, `appendEvent`, `replaceManifest*`, `replaceLibraryEntities`, `replaceDesiredAssets`. Filesystem layout and staging live in `WLREStaging.swift`.

### watchOS reception

`WLREWatchReceiver` (+ assets extension) covers receiver, receipt processor, verification engine, manifest importer, library commit engine, inventory manager and recovery coordinator. `WSEWatchSessionManager` (existing single delegate) owns `WCSession`, stages WLRE files synchronously and dispatches envelopes/files to the receiver with completion callbacks; `WSEWatchBackgroundCoordinator` waits for WLRE pending work and receiver busy state before completing `WKWatchConnectivityRefreshBackgroundTask`.

### Offline playback

`WLREPlaybackSource`, `WLREOfflineAvailabilityIndex`, `WLREOfflinePlaybackResolver`, `WLREOfflinePlaybackValidator`, `WLREPlaybackAssetLeaseManager`, `WLREInstalledAsset`; watch integration in `LWAppCoordinator` (`localResolver`, `streamQueueResolver`, `playSong`, `playPlaylist`, `playCollection`, `playLocalQueue`, `onLocalTrackStarted`, `applyReplicatedLibrary`) and `LWLibraryStore.applyReplicatedLibrary`. See Offline playback doc.

### Diagnostics

`WLREEventName`, `WLREMetricsCollector`, `WLREHealthMonitor`, `WLREDiagnosticsSnapshot`, `WLREDiagnosticsEngine`, `WLREJournalEvent`, `WLREFailureClassifier`, `WLREProblemTrack` (coordinator), `WLREDiagnosticsView` (DEBUG builds). The event journal is stored in `replication_events`, bounded by `WLREConstants.eventJournalMaximumRows` (5 000) and `eventJournalMaximumAge` (14 days); `pruneEvents` runs during reconciliation and background work.

---

## 3. iOS orchestration

### 3.1 Mandatory entry point

```swift
@MainActor
func downloadingLibraryOnWatch() async
```

Declared on `WLRECoordinator` (`OpenTune/OpenTune/WatchSync/WLRECoordinator.swift`). It awaits `downloadingLibraryOnWatch(trigger: .automaticLibraryDownload)`, which performs the complete reconciliation lifecycle through `reconcile(trigger:)` → `engine.reconcile(trigger:)`:

1. Preference validation (`automaticDownloadEnabled`, `paused`; see §3.5).
2. Account validation (`refreshIdentity`: paired watch + authorized `accountScope` + target device id; no content before pairing is authorized).
3. Device validation (the WCSession is paired and the watch app is installed; otherwise the pass records `sessionActivation` state and returns without blocking).
4. Session activation validation (`WCSession.activationState`; work is durable, so an inactive session means “persist and wait”, not failure).
5. Persistent state restoration (session, manifest root, ledger, inventory meta, receipts, reservations, staged files, outstanding system transfers).
6. Existing transfer reconciliation (`outstandingOperationIDs()` compared with `transport_jobs`; missing/expired/cancelled classification).
7. Library enumeration (off-main).
8. Library revision calculation (revision fingerprint; unchanged fingerprint keeps the current revision and reconciles instead of rebuilding; new revision builds a new immutable manifest).
9. Manifest generation (streamed builder, pages persisted on the sender, root persisted).
10. Inventory comparison (digest + pages; ledger repair; missing assets only).
11. Storage negotiation (planner + reservations).
12. Asset eligibility evaluation and preparation (bounded, pipelined).
13. Durable queue creation (transport jobs and ledger states).
14. Transfer scheduling (adaptive window, pump).
15. Receipt processing (already handled by inbound path; pending receipts reconciled).
16. Recovery scheduling (inconsistencies recorded, retry scheduled).
17. Completion verification (`WLREReconciliationEngine.completionReport`; UI never claims completion before the watch's final receipt and matching digest).

The pass **never blocks indefinitely waiting for the watch**. It persists work, submits what the window allows, schedules a retry/background opportunity if needed, and returns when its execution opportunity is complete.

Repeated calls are safe: the coordinator serializes passes through a single-flight gate. If a call arrives while a pass is running, `pendingTrigger` is recorded and a follow-up pass runs immediately after the current one, so no trigger is lost. Concurrent callers do not start competing full-library downloads.

### 3.2 Triggers

`WLRETrigger` cases include: automatic library download, initial pairing, library synchronization, enabling Automatic Download Library, Download Now, library mutation (song added/liked/imported, playlist created/changed, album saved, asset updated), watch inventory update, transfer completion, verification receipt, missing/corrupted asset, application launch, account restoration, watch reconnection and background processing opportunities.

- Pairing: `WSEEngineCoordinator.completePairing` and `WLRECoordinator.pairingDidComplete()`.
- Account changes: `WSEEngineCoordinator.setAccountID` → `accountDidChange()` (suspends old account; validates stale content).
- Launch: `LCWWatchIntegration` starts `WLRECoordinator.shared.start(library:)`; `WLRECoordinator` runs an initial reconcile when pairing is authorized.
- Library mutations: Combine subscriptions on `Library` and `DownloadProgressObserver` coalesce with a debounce; persisted `revision`/`fingerprint`/ledger mean lost in-memory triggers cannot lose desired state.
- Receipts/inventory/files: `WSESessionManager` WLRE handlers call `WLRECoordinator.handleIncoming`, `handleStagedIncomingFile`, `handleTransferFinished`.
- Background: `WLREBackgroundScheduler` (BGAppRefresh `com.opentune.watch.library.refresh`, BGProcessing `com.opentune.watch.library.processing`); see Background execution doc.

### 3.3 Reconciliation pass states

`WLRESessionState`: `idle`, `validating`, `discoveringLibrary`, `buildingManifest`, `sendingManifest`, `reconcilingInventory`, `preparingAssets`, `transferring`, `awaitingWatchVerification`, `blockedByStorage`, `blockedBySession`, `paused`, `recovering`, `complete` (plus terminal/transient failure handling in `WLRESessionStateMachine`). Transitions are applied through the state machine and persisted as events with correlation ids (`manifestID`, `operationID`, `assetID`).

### 3.4 Completion barrier

The engine computes `WLRECompletionReport` from persisted state and watch reports only. Completion requires all of: discovery complete, manifest validated, all pages received by the watch, relationships committed on the watch, every eligible asset installed and verified, no unresolved eligible failures, watch inventory digest verified and matching, offline index consistent. Restricted/permanently unavailable tracks are reported separately (`completeWithUnavailable`); storage-blocked and temporarily failing tracks keep the report incomplete with an explanatory headline. The watch sends `WLREWatchCompletionReceipt` only under the same condition for its committed revision; the iPhone reconciles that receipt against its current desired revision (`handleCompletionReceipt` checks revision, manifest id, eligibility counts and inventory digest). UI strings never exceed what the report proves.

### 3.5 Preferences

Stored per account and paired device in `UserDefaults` under `wlre.preferences.v1.<scope>.<device>` (`WLREStoredPreferences`: `automaticDownloadEnabled`, `paused`, `updatedAt`):

- No stored value → `automaticDownloadEnabled = true`, `paused = false`. The default is written once; an explicit `false` is never overwritten by migration or defaulting logic.
- `setAutomaticDownloadEnabled(_:)`, `downloadNow()`, `pauseDownloads()`, `resumeDownloads()`, `retryFailedDownloads()`, `verifyDownloadedLibrary()`, `refreshWatchInventory()`, `removeDownloadedMusic()`.
- `removeDownloadedMusic()` records `wlre.suppressedRevision` = current revision and sends the removal control message; the engine does not automatically re-download that revision. Download Now, or a new library revision, clears the suppression.
- Disabling automatic downloads only stops future automatic scheduling; existing downloads and metadata stay.

UI: `WLREDownloadsSection` in `WLRELibraryDownloadsView.swift`, embedded in the Listenify Connect Apple Watch management screen (`LCWDeviceManagementView`) under the section title **Library Downloads**, toggle **Automatic Download Library**, description “Automatically download your entire music library to your Apple Watch, even when its screen is off, so you can listen without your iPhone.”, default on. Controls: Download Now, Pause Downloads / Resume Downloads, Manage Storage (opens `WLREStorageManagementView`), View Download Details (`WLREDownloadDetailsView`), Retry Failed Downloads, Verify Downloaded Library, Remove Downloaded Music (confirmation required). DEBUG builds add `WLREDiagnosticsView`.

### 3.6 Accuracy of progress

`WLREProgressSnapshot` is computed from persisted ledger/summary/completion state: session state, ledger summary, completion report, watch storage, manifest id, library revision, expected/received manifest page counts, last successful replication, last error, lifecycle stage, and optional fractions for discovery, preparation, transfer, verification and final reconciliation. Fractions are `nil` (indeterminate) when totals are unknown. Sender-side transport completion does not increment “verified offline” counts; only verified receipts/inventory do. Duplicate playlist references do not inflate unique asset counts. No estimated completion time is shown.

The section displays: overall status, total discovered tracks, unique audio assets, eligible audio assets, verified offline tracks, tracks awaiting preparation / transport / verification, temporarily unavailable tracks, restricted tracks, storage-blocked tracks, downloaded bytes, remaining eligible bytes, last successful replication and current library revision, each from the snapshot.

### 3.7 Pause, resume, disable, remove

- Pause: `engine.setPaused(true)` persisted; no new preparation or submissions; in-flight files that reach the watch still verify/install; queued system transfers are cancelled through `cancelFileTransfers` where the transport supports it; verified music stays.
- Resume: clears pause, reconciles outstanding transfers, recovers staged files, requests inventory, schedules only missing work.
- Disable automatic: stops automatic triggers; manual controls still work.
- Remove: durable control message to the watch; watch deletes installed audio except leased files and reports counts; iPhone updates its ledger from the control report and the follow-up inventory; suppression prevents immediate re-download.

---

## 4. watchOS receiver

`WLREWatchReceiver.shared` (`@MainActor`) is configured from the watch's persisted pairing (`LWAppCoordinator.engine.isPaired`, `peerDeviceID`, `accountScope`). It never creates a `WCSession`.

Flow for a received **user-info envelope** (`WSEWatchSessionManager.deliver`):

1. `onWLREEnvelope` is called on the main actor; the session increments `wlrePendingCount` before dispatch and the receiver calls `done` when processing completed.
2. `handleIncomingEnvelope` validates the envelope against the watch's own identity and account; failures are recorded (`invalidEnvelope`, classified) and dropped.
3. Kinds: manifest root / manifest page (inline), control, inventory request. Audio envelopes without a file are rejected (`audioEnvelopeWithoutFile`).
4. Manifest root: decode, `validate(root:expectedAccountID:expectedDeviceID:)`, ignore stale/duplicate revisions, persist, try commit.
5. Manifest page: decode/validate, validate against the known root, ignore duplicates, write per-page crash journal, persist page + page receipt, remove journal, try commit.
6. Commit runs off the main actor (`Task.detached`): decode every page, validate against the root, derive desired assets and eligible bytes; requires `entities.count == expectedEntityCount`; then, in one transaction sequence, `replaceLibraryEntities`, `replaceDesiredAssets`, `markManifestCompleted`, persist committed revision/manifest id, prune unreferenced installed assets, rebuild the offline index, notify UI, and send commit report, inventory, storage report and completion receipt if ready.

Flow for a received **file** (`session(_:didReceive: file:)` on the delegate queue):

1. If metadata contains a WLRE envelope, `WLREIncomingStager.shared.stageSynchronously(sourceURL: file.fileURL, envelopeData:)` moves (or copies) the temporary file into the account's `Staging` directory as `<operationID>.<ext>` and atomically writes `<operationID>.journal.json` before returning. The extension is `wlre.fileExtension` sanitized by `WLREEnvelopeCodec.sanitizedExtension`.
2. `wlrePendingAdded()`, dispatch to `onWLREFile` on the main actor, `notifyBackgroundCoordinator()`.
3. `handleStagedIncomingFile(url:journal:)` validates journal scope against the watch identity, checks identifiers/digest/byte count, rejects duplicate operations (existing verification job), persists a `WLREVerificationJob`, sends a `durablyReceived` receipt, and starts the verification queue.
4. Verification (`processVerificationJob`, off-main hashing): file exists; supported extension; non-empty; expected byte count matches (if given); incremental SHA-256 equals the expected digest (if given); `AVURLAsset.load(.isPlayable)` is true. On failure: category/code receipt (`rejected`), staged file quarantined on checksum mismatch (retention 24 h) or removed, job failed and deleted (the sender retries).
5. Install: write install-intent sidecar (`Recovery/<jobID>.install.json`), content-addressed destination `Audio/<sanitized sha256>.<ext>` (reused if an identical valid file exists; otherwise moved/copied atomically with backup exclusion), remove the staging journal, commit storage record + inventory entry in SQLite, remove the intent. If the DB commit fails, the intent remains and launch recovery recreates the record; the job is rescheduled.
6. On success: job verified/deleted, events `watch.asset.verified` / `watch.asset.installed`, `availableOffline` receipt with verified digest and byte count, offline index rebuilt, UI projection refreshed, debounced inventory digest and completion check scheduled.

Control handling: `removeDownloadedMusic` (lease-aware removal + control report + inventory), `reportStorage`, `refreshInventory`, `verifyDownloadedLibrary` (re-hash every installed record, remove invalid records/files not leased, report failures so the sender resends), `pruneUnreferencedAssets`, `pauseDownloads`/`resumeDownloads` (no new scheduling exists on the watch; receipts and safe installation continue).

Independent library database: committed manifest entities (tracks, playlists, playlist entries, favorites, assets) are stored in the watch's own `library_entities` and `desired_assets` tables. `replicatedLibrary()` projects them into `LCWLibraryTrack`/`LCWPlaylistSummary`/playlist order; `applyReplicatedLibrary` merges that projection into `LWLibraryStore` (tracks that exist only in the manifest become browsable; local favorites/history/watch-created playlists are preserved). The watch can launch, browse and play with the iPhone powered off; it does not wait for any remote heartbeat.

Incoming file staging is synchronous and minimal. Hashing, database work and manifest assembly are never performed in the WCSession delegate callback.

---

## 5. Concurrency and isolation model

- Shared core types are `Sendable` value types; `WLREPersistentStore`, `WLREIncomingStager`, `WLREOfflineAvailabilityIndex` and `WLREPlaybackAssetLeaseManager` are thread-safe reference types (`NSLock`/`NSRecursiveLock`) with no main-actor requirement, so they can be used from detached tasks.
- `WLRECoordinator` and `WLREReplicationEngine` are `@MainActor`; database calls are synchronous and short (SQLite in WAL mode), while heavy work (enumeration record building, manifest page encoding, source hashing, watch commit assembly, watch verification hashing, installed-asset verification) runs in `Task.detached(priority: .utility)`.
- `WLREWatchReceiver` is `@MainActor`; its detached closures return `Sendable` results only.
- One authoritative `WCSession` delegate per process. The iOS delegate (`WSESessionManager`) and watch delegate (`WSEWatchSessionManager`) are `@unchecked Sendable` NSObject delegates with locked state. WLRE attaches handlers; it never calls `WCSession.default.delegate = …` or `activate()`.
- WCSession delegate callbacks for WLRE files do only synchronous file staging; main-actor hops use `DispatchQueue.main.async` with an explicit completion so background task completion can wait for actual processing.

---

## 6. Error handling and failure taxonomy

Failures are classified by `WLREFailureClassifier` and handled per category (see Protocol doc §6.3). Records write `last_error_domain`, `last_error_code`, `next_retry_date` on the ledger and a `recovery_operations` row or `replication_events` entry. Temporary failures never remove an asset from desired state. Permanent restrictions change only eligibility (never the track record), and completion reporting distinguishes restricted/unavailable tracks from incomplete replication. `WLREHealthMonitor.evaluate(...)` condenses session state, last error, completion, storage and pending work into `.healthy`, `.attention` or `.blocked` for the UI and diagnostics.

---

## 7. Known limitations and open verification

- No compiler, SDK, simulator or device was available in the environment where this change was written. The code was reviewed statically (balanced syntax, cross-checked store member calls, reference/type existence scans), and unit/protocol tests were written but **not executed**. See the Implementation report for the complete list of unverified items and required device tests.
- watchOS scheduling determines when transfers and background tasks run; WLRE provides durable eventual completion, not an immediate deadline.
- WatchConnectivity itself does not provide application-controlled byte-range resumption for `transferFile`; WLRE relies on whole-file transfer with receiver-side resumption of *processing* and inventory-based repair. No application-level chunking protocol is implemented; unusually large files are transferred whole with file-based transport, incremental hashing and bounded transfer windows. See Protocol/Testing docs.
- Artwork and lyrics are enumerated as optional metadata only for the audio dependency graph decisions (`.album`, `.artist`); the current manifest carries track artwork URLs and does not transfer artwork/lyrics binaries. Audio completeness is tracked independently from optional metadata completeness.
