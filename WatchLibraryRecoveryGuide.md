# Watch Library Replication Recovery Guide

Ordinary failures — lost acknowledgements, interrupted transfers, crashes between file and database operations, app suspension, device restarts, corrupted files, storage exhaustion, unknown storage, stale devices/accounts — must be recoverable **without deleting the app, erasing data, or re-pairing the watch**. This guide lists every inconsistency the recovery paths detect, how they are detected, and the deterministic action taken. It applies to both nodes.

Nothing in recovery deletes a verified audio file while it is leased by playback. Nothing removes an eligible asset from the desired library because of a temporary failure. Recovery is idempotent: running it repeatedly produces the same state.

---

## 1. Recovery entry points

| Node | Entry point | When |
|---|---|---|
| iPhone | `WLREReplicationEngine.reconcile` (state `.recovering` when inconsistencies were found) | Every trigger: launch, foreground/background, pairing, account, connection, receipts, inventory, completion callbacks, background tasks, manual Reconcile Now |
| iPhone | `WLRECoordinator.handleBackgroundOpportunity()` | BGAppRefresh / BGProcessing |
| iPhone | `WLREReplicationEngine.recoverOnLaunch`-style pass inside reconcile (outstanding transfers vs jobs, stale reservations, prepared files missing, staged files, receipts without jobs, ledger jobs without proof) | `WLRETrigger.applicationLaunch`, `.watchReconnected`, `.accountRestored` |
| Watch | `WLREWatchReceiver.recoverOnLaunch(now:)` | First configuration of an identity (launch/pairing), `connectionChanged()` after identity change, connection changes |
| Watch | `WLREWatchReceiver.handleStagedIncomingFile` → `processVerificationJobsIfNeeded` | Every incoming file |
| Watch | `verifyInstalledAssets(now:)`, `pruneUnreferencedAssets(now:)`, `removeAllDownloadedAssets(now:)` | Verify control, revision commit, removal control |
| Watch | retry scheduling on reconnection (`sendPendingState`), debounced inventory/completion checks | Every connection change, install burst |

Every recovery event is recorded in `recovery_operations` (`store.recordRecovery(kind:detail:outcome:accountID:deviceID:resolved:now:)`) and surfaced in diagnostics; notable lifecycle events go to `replication_events` (bounded journal).

---

## 2. Inconsistency → deterministic action

### Transport and ledger (iPhone)

| Inconsistency | Detection | Action |
|---|---|---|
| Persisted transport job, no matching outstanding system transfer, no watch proof | `outstandingOperationIDs()` compared with `transport_jobs` during reconcile | Resubmit according to retry policy (job attempts/nextRetryDate); duplicate delivery harmless |
| Outstanding system transfer with no persisted job (crash after submit before DB) | `outstandingOperationIDs()` contains an operation id not in `transport_jobs` | Correlate by operation id from system metadata; if the job row is truly absent, do not resubmit blindly — watch inventory/receipts decide; the desired asset remains and is scheduled only if the watch does not prove it |
| Transfer job with receipt `rejected` | Receipt processing | Ledger records failure category/code, increments attempts, sets `nextRetryDate`; asset stays desired. Checksum mismatch → retransmit from verified source; unsupported format → permanent unavailability for that asset; storage → wait for capacity |
| Job submitted, file transferred, but watch never installed (no receipt/inventory) | Commit/inventory digest comparison; missing eligible assets | Schedule only that asset again after backoff; never mark offline |
| Ledger says eligible offline, watch inventory lacks it | Inventory comparison (`missingEligibleAssets`) | Remove offline bit (derived per-report), schedule the asset again |
| Ledger lacks offline, watch inventory proves it (lost ack) | `ledgerRepairs` + `applyInventoryToLedger` with verified digest | Repair ledger to verified/availableOffline without retransmitting audio |
| Receipt for an unknown/deleted job | `insertReceipt` + job lookup | Receipt is still persisted idempotently; if it proves `availableOffline`, ledger/inventory state is updated from it; no crash |
| Receipt out of order or duplicate | `insertReceipt` returns false; stage ordering | Duplicate ignored; earlier stage never regresses an installed/verified asset |
| Prepared source file missing on disk | Staging/source path existence check before submission | Ledger preparation state reset, asset re-prepared (local re-resolve or remote download again) |
| Wire-side transfer finished with error | `handleTransferFinished(operationID:errorDescription:)` | Attempt recorded with classified category, job scheduled for retry (unless cancelled/paused), ledger `lastError*` updated |
| Stale storage reservation | `expireReservations(now:)` / `activeReservations` vs job state | Released; its bytes stop reducing usable capacity |
| Old revision jobs still queued | Reconcile compares job `desired_revision`/manifest with current revision | Jobs for superseded revisions are cancelled/deleted when no longer desired; desired assets of the new revision are reconciled by asset id/version; unchanged verified assets are untouched |
| Stuck reconciliation marker / pending trigger | Coordinator single-flight gate (`pendingTrigger`) and persisted retry marker | A follow-up pass runs; `scheduleRetry(after:)` ensures a background opportunity is requested while work remains |
| Incomplete/missing watch manifest pages | Watch commit report / inventory comparison / page request | Missing pages only are resent (`handlePageRequest`); root resent if watch reports no root |
| Storage capacity unknown | Storage report `.unknown`/`.temporarilyUnavailable` or older than expected | `WLREStorageReservationPlanner` returns `.capacityUnknown`; sender requests a fresh storage report (`reportStorage` control, throttled by `lastStorageRequestAt`) and retries with the `unknownStorageCapacity` backoff; never blocks forever, never treats as zero |
| Watch storage insufficient | `.waitForStorage` / report `.insufficient` | New submissions for bytes that cannot fit wait; verified downloads and metadata stay; desired state stays; storage-blocked count reported; resumes automatically after a newer report allows |
| Account/device mismatch on inbound envelope | `validate` fails (`accountMismatch`, `deviceMismatch`) | Reject before state change; recorded as recovery outcome; desired state for the current account is untouched |
| Watch replaced/re-paired | Pairing generation/device identity change (`pairingDidComplete`, `accountDidChange`, `sessionStateChanged`) | Old engine torn down (`teardownEngine`), new identity configured with its own store/ledger; old watch inventory is never used as proof for the new watch; fresh reconciliation for the new watch |
| Account switched | `accountDidChange` | Old-account replication suspended; old-account directories/stores remain scoped by account and are not played under the new pairing; envelopes for the old account are rejected |
| Paused while jobs queued | Persisted `paused` preference | No new preparation/submission; queued system transfers cancelled where supported; delivered files may still verify/install; resume reconciles everything |
| Removal suppression | `wlre.suppressedRevision` | After Remove Downloaded Music, automatic re-download of that revision is suppressed; Download Now or a new revision clears it |

### Reception, verification and installation (Watch)

| Inconsistency | Detection | Action |
|---|---|---|
| Received file without verification job (crash between staging and DB row) | `pendingJournalEntries()` sidecar exists, job missing | Recreate `WLREVerificationJob` from the sidecar, send `durablyReceived` receipt, process queue (`orphanedStagedAssetRecovered`) |
| Sidecar whose staged file is gone | `pendingJournalEntries().orphanSidecars` | Remove the sidecar (`stagedFileWithoutJournalRemoved` path / orphan cleanup) |
| Staged file without sidecar | `filesWithoutJournal()` | Untrusted (crash before sidecar write). Removed after 30 minutes; never installed |
| Duplicate file for the same operation | Existing verification job with same `operationID` | Second staged file removed; existing job/file kept |
| Invalid journal scope/identity | `handleStagedIncomingFile` checks account/target/id/digest/byte count | Staged file removed (or rejected receipt when asset identity is parseable), recovery recorded |
| Manifest root without pages | Commit check `received.count == expectedPageCount` fails | `requestManifestPages` for missing indices with 30 s debounce; pages accepted in any order |
| Page received twice | `fetchManifestPagePayload` exists | Ignored; present page kept; commit re-checked |
| Page conflicts with root / fails digest / wrong revision | `decodeAndValidatePage`, `validate(page:against:)` | Not persisted; page requested again; recovery recorded |
| Crash between page write and DB row | `Journals/page-<manifestID>-<index>.json` | Launch recovery re-imports the page payload then removes the journal |
| Crash after all pages present before commit marker | Commit check sees complete pages with no `manifestCompletedAt` | Re-runs idempotent commit (entities, desired assets, marker) from persisted pages; previous library kept until this succeeds |
| Entity count mismatch at commit | `entities.count != root.expectedEntityCount` | Commit rejected (revision not applied), recovery recorded; previous committed library stays |
| New revision supersedes old | `replaceLibraryEntities`/`replaceDesiredAssets` for revision N | Old manifest pages/roots pruned beyond retained revisions; installed files kept until pruned by asset id+version and lease check |
| Verified file missing/size mismatch/digest mismatch | `verifyInstalledAssets(now:)` or `rebuildOfflineIndex` existence check | Storage record + inventory entry removed; file deleted if unreferenced by another record and not leased; failure report (`installedAssetInvalid`, `checksumMismatch`) sent so the sender resends that asset only; if leased, deletion deferred and reported |
| Install interrupted after file move before DB commit | `Recovery/<jobID>.install.json` intent sidecar | Launch recovery finds the permanent file with matching size and recreates storage record + inventory entry (`interruptedInstallRecovered`), removes intent; if the file is missing, intent is removed and the asset is not counted |
| DB commit failure while saving storage record | `saveAssetStorageRecord`/`upsertInventoryEntry` throws | Intent sidecar retained; job rescheduled (15 s); recovery recreates record from intent; staged/permanent verified bytes are not lost |
| Verification failure (checksum, byte count, empty, unsupported, not playable) | Verification pipeline | Staged file removed or quarantined (checksum mismatch, 24 h), `rejected` receipt with category/code, job removed; sender retries from verified source |
| Inventory table disagrees with storage records | `inventoryMeta` vs recomputed `inventoryDigest(currentInventoryEntries())` in recovery | `replaceInventory` rewrites inventory and meta from verified storage records; digest resent to sender |
| Asset installed before manifest commit | Desired assets for current revision do not yet map the track | Storage record is kept; offline index maps track when manifest commits (`rebuildOfflineIndex`); no re-download |
| Offline index stale after install/remove/prune/commit | `rebuildOfflineIndex()` called after each of these operations and on launch | Index rebuilt from SQLite records + committed desired assets |
| Playback lease blocks deletion | `leases.isLeased(assetID:)` | Removal/prune/verify deletion skips the file, counts it as deferred (`deferredByPlaybackLease`), reports it; retried when lease released |
| Quarantine growth | Directory listing during launch recovery | Files older than 24 h removed |
| Outbox/pending send failure | `sendWLREUserInfo` returns false or outbox full | Recorded (`watchEnvelopeNotQueued`); `sendPendingState` resends commit report, inventory, storage report and completion receipt on connection change and launch recovery |
| Completion never sent because an eligible asset is missing | `sendCompletionReceiptIfReady` counts unique eligible assets vs verified inventory | No receipt until every unique eligible asset is verified; the sender keeps scheduling missing assets; UI never claims completion |
| Completion receipt sent for an older revision | Sender `handleCompletionReceipt` checks revision/manifest/inventory digest against current | Older receipts do not confirm the current revision; current revision keeps reconciling |

---

## 3. Crash-consistency matrix

| Termination point | Durable facts after restart | Recovery action |
|---|---|---|
| After creating a preparation job | Desired asset + preparation job persisted | Preparation resumed or retried; existing verified file reused if present |
| During remote audio download | Existing download manager state + WLRE preparation job | Existing manager resumes/restarts; WLRE continues polling; signed URL resolved again if expired |
| After preparing a source file | Verified local/staging file + ledger prepared | If file exists and verifies, submission continues; if missing, re-prepare |
| Before submitting a transfer | Transport job persisted, not outstanding | Submitted on next pass |
| Immediately after submitting a transfer | Job persisted + system outstanding transfer | Correlated by operation id; not resubmitted |
| After receiving a file (before move) | Nothing durable on the watch | Sender sees no receipt/inventory and eventually resubmits; duplicate delivery is harmless if the original still arrives |
| After moving file to staging | Staged file + sidecar | Verification job recreated if missing; otherwise processed normally |
| During verification | Job `verifying` + staged file | Re-run verification from scratch (idempotent) |
| After permanent file installation (before DB commit) | Permanent content-addressed file + install intent | Storage record + inventory recreated from intent |
| Before committing storage/inventory DB transaction | SQLite transaction rolls back | Intent retained; job rescheduled; record recreated on recovery or next verification |
| After committing DB record, before receipt | Storage record + inventory entry present | Debounced inventory/completion resend on launch recovery/connection change; sender repairs ledger from inventory without retransmission |
| After persisting receipt, before sending | Receipt inserted locally (watch has no receipt table for asset stages; the stage event is journaled) | Pending state functions resend inventory, commit report, completion receipt; sender requests inventory if needed |
| After sending acknowledgement, before sender processes | Sender SQLite unchanged; watch inventory holds truth | Sender requests/accepts inventory; lost-ack repair |
| After sender processes acknowledgement | Ledger offline + transport job state | Normal completion; no recovery needed |
| During manifest replacement (watch) | Old revision committed rows intact until new commit transaction(s) succeed; pages persisted; pages journal | Next pass re-attempts commit from persisted pages; old library remains usable meanwhile |
| During manifest build (sender) | Some pages/root persisted or none; desired revision computed from library state | Next pass rebuilds idempotently for the same fingerprint/revision; watch ignores incomplete manifests and requests missing pages |

Guarantees after recovery: no verified audio is deleted without cause; no duplicate logical installation (content-addressed files, unique storage records, idempotent receipts); no permanently stuck transfer (jobs keep retry dates and are reconciled against system transfers); no false completion (barrier requires watch proof); the previously playable library is not destroyed before a replacement revision commits.

---

## 4. Storage recovery procedures (user-facing)

- **Manage Storage** shows measured watch storage from the last `WLREStorageReport` (or “Storage unknown” when the watch could not measure), what Listenify uses (permanent audio, artwork, lyrics, database, staging, reservations, safety reserve), and actions: Refresh Storage Report, Verify Downloaded Library, Remove Downloaded Music (confirmation required).
- If the watch reports insufficient space: the iPhone keeps desired state, downloads/downloads as many assets as fit, reports the remaining eligible assets and required capacity, and resumes automatically when the watch reports more space. The UI shows “Waiting for available storage” and never marks the library complete.
- If capacity is unknown: the UI says storage is unknown; the sender requests a fresh report and retries with the `unknownStorageCapacity` backoff. It does not assume zero, and it does not assume enough.
- Removing music: keeps the library metadata; deletes audio on the selected watch only; playback-leased files are deferred and reported; the iPhone source library and iPhone downloads are untouched; automatic re-download is suppressed until Download Now or a newer revision.

---

## 5. Diagnostics for a stuck song

`WLREProblemTrack` (coordinator `problemTracks(limit:)`) and `WLREDiagnosticsView` (DEBUG builds) answer “why is this song not offline?”:

1. Ledger entry for the asset (eligibility, preparation/transport/verification/installation states, attempt count, last error domain/code, next retry date, verified digest/bytes).
2. Event journal filtered by `assetID` (`store.events(assetID:)`) shows the lifecycle: root/page created, job persisted, file submitted/completed/failed, staged, verified, installed, rejected, receipt reconciled.
3. Recovery operations list recent inconsistencies and outcomes.
4. Diagnostics snapshot: account scope, device identity, session state/activation/reachability, pending WatchConnectivity content, outstanding file/user-info transfer counts, manifest id/revision, expected/received page counts, ledger summary (prepared/submitted/durably received/verified/installed/pending receipts), storage reservations and last watch storage, completion headline/status, recent classified failures, last background opportunity, last playback resolution, recent redacted events. Exports redact identifiers/tokens and never include signed URLs.
5. DEBUG-only actions: Reconcile Now, Refresh Inventory, Verify Local Assets, Retry Recoverable Failures, Export Diagnostic Report, Inspect Manifest, Inspect Transfer Ledger, and fault simulations (transport interruption, lost acknowledgement, corrupted asset, unknown storage). Destructive diagnostic actions are separated and require confirmation.

Process for a stuck asset: check eligibility (restricted vs eligible); if eligible, check preparation (source resolution / download failure), then storage decision (blocked/unknown), then transport job/attempts, then receipts, then watch verification/rejection, then inventory. Each stage has a persisted state and a deterministic next action, so the failure is always attributable.

---

## 6. What recovery deliberately does not do

- It does not delete the watch library database, the account storage folders, the user's iPhone source files, or verified watch downloads to “fix” a problem.
- It does not require re-pairing or app reinstall for ordinary failures. Re-pair/watch replacement starts a new identity cleanly, but that is a user action, not a recovery step.
- It does not remove eligible assets from desired state because of repeated failures; retry frequency is reduced and diagnostics surfaced instead.
- It does not mark completion from sender-side evidence.
