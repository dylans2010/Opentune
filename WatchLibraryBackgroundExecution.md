# Watch Library Background Execution

This document explains how Automatic Download Library keeps making progress while the Apple Watch display is off, Listenify is not open, the iPhone app is suspended, or the devices are temporarily apart. It also states clearly what watchOS and iOS do not guarantee.

Apple references:

- Transferring data with WatchConnectivity — <https://developer.apple.com/documentation/watchconnectivity/transferring-data-with-watch-connectivity>
- `WCSession` (`hasContentPending`, `outstandingFileTransfers`, `outstandingUserInfoTransfers`, `activationState`) — <https://developer.apple.com/documentation/watchconnectivity/wcsession>
- `WKWatchConnectivityRefreshBackgroundTask` — <https://developer.apple.com/documentation/watchkit/wkwatchconnectivityrefreshbackgroundtask>
- Using background tasks on watchOS — <https://developer.apple.com/documentation/watchkit/using-background-tasks>
- BackgroundTasks (iOS `BGTaskScheduler`, `BGAppRefreshTaskRequest`, `BGProcessingTaskRequest`) — <https://developer.apple.com/documentation/backgroundtasks>
- `WCSessionFile.fileURL` (temporary URL) — <https://developer.apple.com/documentation/watchconnectivity/wcsessionfile/fileurl>

---

## 1. Execution model assumed by the design

1. WatchConnectivity collects `transferFile` and `transferUserInfo` submissions made by the iPhone and delivers them to the watch when the system decides — typically when the watch wakes, has connectivity and grants the companion app an execution opportunity. The watch display does not have to be on and Listenify does not have to be in the foreground. The system does not promise a delivery time, ordering, or exactly-once delivery.
2. On watchOS, delivered content is accompanied by a `WKWatchConnectivityRefreshBackgroundTask` (through the app delegate / SwiftUI background task handling). The app must keep the task incomplete until it has handled the delivered content and persisted its state, then call `setTaskCompletedWithSnapshot(_:)`.
3. On iOS, `BGTaskScheduler` tasks (`BGAppRefreshTaskRequest`, `BGProcessingTaskRequest`) are granted opportunistically. Registering them does not guarantee a specific time or that they run at all, especially after the user force-quits the app. They are only scheduling hints.
4. There is no public API that keeps a watch app running for arbitrary background sync. WLRE uses **no** extended runtime session, no fake workout, no silent audio, no private API, no artificial timers, no forced screen wake. Audio background mode is used by the existing playback engine for actual audio playback, not for replication.
5. A sleeping watch is not a failed watch. Nothing in the protocol treats elapsed time as failure; work stays persisted until an execution opportunity arrives.

---

## 2. iPhone side

### 2.1 Submission without the management screen

`WLRECoordinator` is independent of any SwiftUI view. `LCWWatchIntegration` calls `WLRECoordinator.shared.start(library:)` at app launch; `LCWDeviceManagementView` merely observes it. Closing the Apple Watch management screen does not stop transfers. Source files for submitted jobs are the library's permanent/verified files or WLRE staging copies whose lifetime is managed by the engine, never by a view.

### 2.2 Session lifecycle

`WSESessionManager` owns the single `WCSession`. At launch it activates the session and configures the WLRE incoming directory (`configureWLREIncomingDirectory`) and handlers (`setWLREHandlers(envelope:file:transferFinished:)`). Activation state changes, reachability changes, watch app installation changes and paired-watch changes are forwarded via `WLRECoordinator.sessionStateChanged()`, `pairingDidComplete()` and `accountDidChange()`. WLRE never calls `WCSession.default.activate()` or sets the delegate.

### 2.3 Background tasks

`WLREBackgroundScheduler` (`@MainActor`, singleton) registers two identifiers, both listed in `project.yml` and `OpenTune/Info.plist` under `BGTaskSchedulerPermittedIdentifiers`:

| Identifier | Request type | Purpose |
|---|---|---|
| `com.opentune.watch.library.refresh` | `BGAppRefreshTaskRequest` | Quick reconciliation: persisted state restore, outstanding transfer reconciliation, receipt/inventory application, small scheduling of work if the window allows |
| `com.opentune.watch.library.processing` | `BGProcessingTaskRequest` | Longer reconciliation pass (preparation, manifest build for large changes, submission refill). `requiresNetworkConnectivity = false` is not assumed; the task runs when the system grants it, and preparation of remote assets uses the existing download manager's own background capabilities |

Registration happens during application initialization (`register()` once). `scheduleNextIfNeeded()` submits requests with an earliest begin date derived from the earliest `nextRetryDate` in the ledger and the current window state; it is called from `WLRECoordinator` after reconciliation and when pending work remains.

Handlers:

- `handle(_ task: BGTask)`: the task is completed `false`/`true` through a `BGTask.expirationHandler` and a single completion path. Expiration cancels the Swift task running the pass; the engine's cancellation checks (`Task.checkCancellation()` between phases and before each detached step) stop it between durable operations, leaving persisted state consistent.
- A pass persists unfinished work before returning: outbound jobs already exist in SQLite before submission, preparations are recorded, and the reconciliation-needed marker plus `nextRetryDate` remain.
- If the iOS app is force-quit, background relaunch is not guaranteed. All state is persisted, so the next launch (or any granted task, or the next incoming watch message/file completion callback) resumes the same work. Nothing depends on in-memory timers.

### 2.4 Remote audio preparation

Remote assets are never downloaded by WLRE itself from a signed URL. `WLRELibraryHost.requestRemoteDownload(trackID:)` asks the existing library download infrastructure (`Library.download(song)`, job tracking in `DownloadProgressObserver.shared.jobsById`), which already performs authorized source resolution and downloads. WLRE records a durable preparation job and polls the job state (`preparationJobState(trackID:)` → queued/resolving/downloading/verifying/paused → active, completed → succeeded, failed → failed(category)). When the download manager completes, a verified local file exists and the pipeline continues with staging, hashing and transport submission. If preparation is interrupted, the preparation job and desired asset remain and are retried; signed URLs are resolved again by the existing manager.

### 2.5 Outstanding system transfers across suspension

Jobs are persisted before `transferFile`/`transferUserInfo` is called. On each pass, `outstandingOperationIDs()` (derived from `outstandingFileTransfers` and `outstandingUserInfoTransfers` metadata, not an in-memory map) is compared with persisted jobs:

- Job submitted but not outstanding and no receipt/inventory proof → retry according to policy (duplicate delivery is harmless).
- Job still outstanding → wait; do not resubmit.
- Transfer completion callbacks (`didFinish fileTransfer` / `didFinish userInfoTransfer`) call `handleTransferFinished(operationID:errorDescription:)` which records the attempt and updates state; completion itself is never treated as watch-side success.

`WSESessionManager.hasContentPending` also exposes WatchConnectivity's pending content flag for diagnostics; background scheduling on iOS does not depend on it.

---

## 3. Apple Watch side

### 3.1 Background task handling

The watch app uses the existing application delegate architecture (`WatchAppDelegate` handling `WKRefreshBackgroundTask` through `WSEWatchBackgroundCoordinator`). There is exactly one handler for `WKWatchConnectivityRefreshBackgroundTask`:

1. `handle(_ tasks:)` calls `activateSessionForBackground()` (configures the incoming directory and activates the single `WCSession` if needed), appends the refresh task to `watchConnectivityTasks`, and starts a watchdog (22 s maximum hold) so a task is never held forever if something goes wrong.
2. `LWAppCoordinator.shared.start()` ensures the engine and `WLREWatchReceiver` are wired before the session delivers pending content.
3. `completeReadyTasks()` completes a task only when **all** of these hold:
   - `WSEWatchSessionManager.shared.hasContentPending == false` (WatchConnectivity has no more queued content to deliver),
   - `WSEWatchSessionManager.shared.hasPendingWLRE == false` (every WLRE envelope and staged file dispatched to the main actor has called its completion),
   - `WSEWatchBackgroundCoordinator.shared.isEngineBusy()` is false (legacy engine busy or `WLREWatchReceiver.shared.isBusy`: verification queue running, manifest work running, volatile work pending).
4. `sessionContentStateChanged()` is called after every message/file, after transfer callbacks, when reachability changes and when WLRE processing finishes (`notifyBackgroundCoordinator()` on the session, and `WSEWatchBackgroundCoordinator.shared.sessionContentStateChanged()` from the receiver). `engineBusyStateChanged()` exists for the same purpose.
5. `WKApplicationRefreshBackgroundTask` runs the existing `LWBackgroundRefresh.runSyncCheck()` and completes; unknown task types are completed immediately.

A WatchConnectivity refresh task is therefore not completed before the delivered content has been moved into durable staging and its main-actor processing (which persists verification jobs or page/commit state) has finished. Where processing exceeds the opportunity, the task completes with persisted unfinished work and the next opportunity resumes it.

### 3.2 What the watch does in one opportunity

1. Restore durable state: the receiver's store is opened lazily from the persisted pairing (`refreshIdentity` → `configureStore`), session tables and `kv_store` hold the committed revision/manifest id, offline index is rebuilt from storage records.
2. Receive pending content: envelopes via `deliver(_:)` (userInfo/applicationContext/message paths; WLRE only uses transferUserInfo and applicationContext), files via `session(_:didReceive: file:)`. Files are moved into `Staging/` with a sidecar synchronously.
3. Persist receipts: `durablyReceived` immediately after the verification job exists; `availableOffline` or `rejected` after processing.
4. Bounded verification work: `processVerificationJobsIfNeeded()` runs the pending queue (jobs whose `nextAttemptAt` is due); each job is hashed incrementally, checked with AVFoundation, installed atomically and committed.
5. Bounded database import: manifest pages are decoded/validated on arrival; the full commit runs only when every page is present and is done once per manifest (duplicate root delivery to an already-committed manifest just re-sends the commit report).
6. Schedule acknowledgements: receipts, commit report, inventory and completion receipt are sent as `transferUserInfo`; `sendWLREUserInfo` queues into an outbox (up to 512 dictionaries) while the session is not active and flushes after activation.
7. Persist unfinished work: verification jobs, staged files with sidecars, install intents, manifest pages and pending page journals are all on disk/SQLite before returning.
8. Complete the background task when the conditions in §3.1 are met.

### 3.3 Activation and outbox

`WSEWatchSessionManager.sendWLREUserInfo(_:)` uses `transferUserInfo` when `activationState` is `.activated` or `.inactive`. If the session is unavailable, the dictionary is queued in `wlreOutbox` and flushed in `updateActivation` once the session becomes active/inactive. In `#if DEBUG && targetEnvironment(simulator)` builds the DEBUG simulator link is used instead (see Testing doc); device builds never compile that path. `sendMessage` is not used for WLRE.

If the outbox is full or sending fails, the receiver records `watchEnvelopeNotQueued` (recovery operation) and `sendPendingState` resends commit report, inventory, storage report and completion receipt on the next connection change (`connectionChanged()` from `LWAppCoordinator.handleConnectionFacts`) and after launch recovery.

### 3.4 Recovery on every available opportunity

`recoverOnLaunch(now:)` runs once per configured identity (launch or first pairing configuration) and whenever `connectionChanged()` finds a new identity. It is idempotent and handles: install intents (crash between file install and DB commit), staged sidecars whose verification job is missing, orphan sidecars, files without sidecars older than 30 minutes, manifest page journals, quarantine retention (24 h), inventory/meta consistency with storage records, offline index rebuild, pending manifest commit, verification queue, and re-sending inventory, storage report and completion state. Details are in the Recovery guide.

---

## 4. Sleeping watch, Sleep Focus, locked devices

- **Display off / wrist down:** WatchConnectivity delivery wakes the app with a `WKWatchConnectivityRefreshBackgroundTask` as the system allows; WLRE is driven entirely by that callback. No screen-awake mechanism exists.
- **Sleep Focus:** no code path depends on Focus state; delivery and processing are the same. watchOS may schedule opportunities less often; work stays queued and durable.
- **iPhone locked / app suspended:** files already submitted to WatchConnectivity stay with the system transfer queue; job source files are in Application Support (not temporary or cache directories), excluded from backup, and not tied to view lifetime. The iPhone does not need to be awake for already submitted transfers to be delivered.
- **Watch or iPhone restart:** after restart, the store is reopened, the session activated, and reconciliation/launch recovery runs from persisted state. Outstanding system transfers that survived are correlated by operation id; missing ones are safely resubmitted.
- **Watch powered off:** the sender keeps jobs queued (or retries submission according to policy); nothing expires desired state. When the watch powers on and connectivity returns, delivery/resumption happens.
- **Storage exhaustion during background work:** the watch's verification/install fails with a classified storage error; the staged file remains; the sender sees the rejection/statement of storage and waits for capacity. Library metadata and verified downloads are untouched.

---

## 5. Timing constants and guards

| Guard | Value | Purpose |
|---|---|---|
| WatchConnectivity background task watchdog | 22 s | Upper bound on holding one refresh task; task completes and persisted work resumes next opportunity |
| Page request debounce | 30 s | Avoids a request storm for missing pages |
| Inventory digest debounce | 1.5 s | Coalesces inventory updates during bursts of installs |
| Completion check debounce | 0.8 s | Avoids repeated completion receipts during install bursts |
| Verification job retry after DB failure | 15 s | Reschedules record commit; intent sidecar covers crash |
| Staged file without sidecar retention | 30 min | Removes untrusted abandoned files after recovery validation window |
| Quarantine retention | 24 h | Keeps rejected bytes briefly for diagnostics |
| Reservation lifetime | 6 h | Expired reservations are reconciled away |
| Event journal | 5 000 rows / 14 days | Bounded retention |
| Receipt retention | 14 days | Acknowledgement-recovery window |
| Safety reserve | 128 MB | Never filled by automatic replication |
| Adaptive window | 8 files / 512 MB default, 3 files constrained, floor 1, ceiling 16 | Bounded submission |

None of these are Apple-documented limits; they are engineering policies chosen for resource safety and documented in code (`WLREConstants`, `WLRERetryPolicy`).

---

## 6. Platform limitations (explicit)

- watchOS decides when background tasks and WatchConnectivity deliveries happen. WLRE cannot guarantee completion time, throughput, or that a given night produces any opportunity. The objective is durable eventual completion under valid conditions.
- `BGTaskScheduler` registration does not guarantee execution; force-quitting the iOS app can prevent background relaunch until the user opens it again.
- WatchConnectivity does not expose application-controlled byte-range resumption for `transferFile`, nor does it promise FIFO ordering across file and user-info queues. WLRE does not claim either; it uses whole-file transfer, independent file staging, idempotent verification and inventory reconciliation.
- A file transfer completing on the sender only means the system finished sending the file; the watch must verify and install it before it counts.
- The watch app cannot run arbitrary code while suspended. Everything WLRE does happens inside app launch, foreground execution, WCSession delivery callbacks, WatchConnectivity background refresh tasks or application refresh tasks.
- `WCSession.isReachable` and `NWPathMonitor` are **not** used as proof that WatchConnectivity can or cannot queue background transfers; WLRE never gates submission on reachability.

---

## 7. Required runtime verification

Because this environment cannot run watchOS/iOS, the following must be executed on hardware before production acceptance (full procedures in the Testing doc):

1. Sleeping watch: start replication, turn the display off, do not open Listenify, confirm background delivery and verified inventory afterward.
2. Sleep Focus with display off.
3. iPhone suspended/locked after files were queued.
4. Connectivity interruption and restoration.
5. Watch restart and iPhone restart during an incomplete transfer.
6. Cold background relaunch from a `WKWatchConnectivityRefreshBackgroundTask` when the watch app was not running.
7. Account switch and watch replacement isolation in the background.
8. Background task expiration (fill the pass longer than the opportunity) and verify persisted work resumes.
