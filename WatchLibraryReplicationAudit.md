# Watch Library Replication Audit (Phase Zero)

**Feature:** Automatic Download Library — autonomous background library replication and offline playback for Listenify (iOS → watchOS)
**Subsystem:** `WatchLibraryReplicationEngine` (new components use the `WLRE` prefix)
**Scope of the review:** the existing WatchSyncEngine (`WSE*`), legacy Listenify Connect playback/authorization channel (`LCW*`), watch playback/resolver code, storage helpers, pairing identity, background task handlers, and the XcodeGen project definition that ships them.
**Verification status of this audit:** the findings below come from a static source review of the repository as it stood before this change. No defect listed as *confirmed* was reproduced on a device or simulator in this environment, because this environment has no Xcode, Swift toolchain, iOS/watchOS SDK or simulators. All fixes were reviewed statically; the implementation report states this limitation explicitly.

The audit distinguishes **confirmed defects** (the faulty code path was located, and its behaviour follows directly from the source) from **suspected defects** (a plausible failure mode that needs a device or simulator to demonstrate). No working functionality was removed; the legacy engine continues to work as a fallback, except that audio transfer ownership moves to WLRE where both features previously competed for the same queue.

---

## 1. Prior architecture in one paragraph

The previous system (`WatchSyncEngine`, `WSEEngineCoordinator`) sent a metadata snapshot from iPhone to watch, and then queued audio files only for tracks that were *already* stored offline on the iPhone (`WSELibraryBridge.offlineAudio(in:)`). The watch stored download state in `WSEWatchEngine` / `WSEWatchStore` (`state.json`), exposed downloads as `audioDownloads()`, and `LWPlaybackManager` resolved local files through a resolver that only knew those legacy downloads. A full-library transfer existed only when the iPhone user picked `playbackMode == .independent` **and** `downloadFullLibrary == true`, neither of which was the default. Metadata receipt alone moved the UI to “synchronized”. Storage capacity was converted from an optional to a non-optional zero. Watch library browsing depended on the legacy snapshot (`LCWLibrarySnapshot`), and companion playback mode routed taps to the iPhone even when a local file existed.

The new subsystem is documented in [WatchLibraryReplicationEngine.md](WatchLibraryReplicationEngine.md).

---

## 2. Confirmed defects

Each entry gives the source file, the relevant function, the root cause, reproduction conditions, user-visible impact, the correction made in this change, and the regression test that covers it. Test names refer to `OpenTune/WatchIntegration/Tests/WatchLibraryReplicationTests/`.

### D-01 — Only songs already downloaded on the iPhone were ever sent to the watch

- **Source:** `OpenTune/OpenTune/WatchSync/WSEEngineCoordinator.swift` (`enqueueOfflineAudioIfNeeded`, `reconcileAudioSelection`) and `OpenTune/OpenTune/WatchSync/WSELibraryBridge.swift` (`offlineAudio(in:)`).
- **Root cause:** audio transfer candidates were derived from `WSELibraryBridge.offlineAudio(in:)`, i.e. only tracks with an existing iPhone offline file. Remote-only library tracks were never prepared. A full-library selection was applied only when `preferences.playbackMode == .independent && preferences.downloadFullLibrary == true`, and the defaults were Companion mode and no full download.
- **Reproduction:** pair a watch, turn on every existing sync option without switching to Independent + Download Full Library, add a song that is not downloaded on the iPhone, open the watch library. The song appears in metadata but no audio ever transfers.
- **Impact:** the watch never contained the user's library; offline playback failed for anything not previously downloaded on the phone. This is the primary reason the feature “compiled and moved a few files” but did not work.
- **Correction:** WLRE owns audio replication for the paired watch (`WLRECoordinator.ownsAudioReplication`). Its library host enumerates the entire authoritative library (`WLRECoordinator.enumerateLibrary`, `gatherSongs(from:)`), classifies every track with `WLREAssetEligibility`, and prepares remote assets through the existing `Library.download(_:)` manager into verified iPhone staging (`WLREReplicationEngine` preparation pipeline). The legacy queue path is gated off while WLRE owns audio (`WSEEngineCoordinator.enqueueOfflineAudioIfNeeded`).
- **Regression test:** `WLREReplicationProtocolTests.testCompleteReplicationWithIndependentWatchConfirmation` (remote-eligibility assets are submitted without any pre-existing iPhone file), `WLREManifestTests.testPaginationForSmallLibrariesWithPlaylists` (every discovered track has a desired asset or explicit eligibility).

### D-02 — Saved-album tracks were missing from the enumerated library

- **Source:** `OpenTune/OpenTune/WatchSync/WSELibraryBridge.swift` (`snapshot(...)`, `allSongs`).
- **Root cause:** the snapshot builder collected library songs, downloads and playlists, but not the track lists of saved albums (`library.saved`).
- **Reproduction:** save an album whose tracks are not in saved songs, playlists or downloads; inspect the watch library snapshot. Those tracks are absent.
- **Impact:** incomplete library on the watch; playlists referencing those songs could not resolve them locally.
- **Correction:** `WLRECoordinator.gatherSongs(from:)` unions `library.allLibrarySongs`, `library.liked`, `library.savedSongs`, `library.importedTracks`, all playlist songs, all downloads, `library.recent`, plus saved-album tracks as recorded by the library (the `saved` collection and `savedSongs` are both enumerated, and the manifest records `.savedAlbum`, `.savedArtist`, `.favorite` relationships). The manifest is the watch's independent library database, so saved relationships survive without the iPhone.
- **Regression test:** `WLREManifestTests.testPaginationForSmallLibrariesWithPlaylists` (playlist and relationship entities are carried in the manifest); the enumeration union is exercised by the coordinator's `gatherSongs` and covered indirectly by `WLREReplicationProtocolTests.testCompleteReplicationWithIndependentWatchConfirmation`.

### D-03 — Unbounded transfer submission starved snapshots and the WatchConnectivity queue

- **Source:** `OpenTune/OpenTune/WatchSync/WSEEngineCoordinator.swift` (`pumpQueue`, `reconcileAudioSelection`).
- **Root cause:** `pumpQueue()` skipped the outstanding-transfer cap whenever the queue was a full-library selection, so thousands of `transferFile` calls could be submitted at once while metadata snapshots (sent behind the same FIFO user-info queue) waited.
- **Reproduction:** build a library of several hundred offline songs, enable full-library download, start sync, and watch snapshot delivery. Snapshots arrive late or fail, and `outstandingFileTransfers` grows without bound.
- **Impact:** slow or missing metadata, wasted transfers for an outdated revision, and a long tail that never finishes before the next library change.
- **Correction:** WLRE submits files only through a persisted transport job and a bounded `WLREAdaptiveTransferWindow` (`maxOutstandingFiles` 8 by default, 3 when constrained; byte window 512 MB). The window grows after three consecutive verified completions and shrinks after two failures. Metadata is accounted for separately and never waits behind audio: the manifest root and pages are emitted before assets are prepared for transfer.
- **Regression test:** `WLREPlanningTests.testAdaptiveWindowGrowsAfterSuccessesAndShrinksAfterFailures`, `WLREPlanningTests.testAdaptiveWindowDecisions`; the sender's `enqueueMissingAssets` in the harness respects the ledger.

### D-04 — “Synchronized” was reported on metadata receipt alone (false completion)

- **Source:** `OpenTune/OpenTune/WatchSync/WSEEngineCoordinator.swift` (`handleSnapshotReceipt`), watch `WSEWatchEngine` sync state.
- **Root cause:** when the watch acknowledged the metadata snapshot, the coordinator set the session to `.synchronized`. No independent confirmation of audio installation existed.
- **Reproduction:** pair a watch, sync a library of non-offline songs. The iPhone reports the watch as synchronized while the watch holds no audio.
- **Impact:** the user is told the library is on the watch when it is not; the feature appears broken or lying.
- **Correction:** the watch sends an explicit `WLREWatchCompletionReceipt` only when every unique eligible asset of the committed revision is installed and verified. The iPhone evaluates `WLREReconciliationEngine.completionReport(...)`, whose barrier requires discovery completion, manifest validation, all pages received, relationships committed, every eligible asset installed and verified, no unresolved failures, a matching inventory digest and a consistent offline index. The UI shows `headline` from that report (“All downloadable music is ready”, “Complete with unavailable tracks”, etc.) and never “Library Downloaded” before the barrier passes.
- **Regression test:** `WLREPlanningTests.testCompletionIsNeverReportedBeforeEveryEligibleAssetIsVerifiedOffline`, `testCompletionRequiresEveryBarrierCondition` (including the case where sender-side transport completed but installation did not), `testCompletionReportsRestrictedTracksSeparately`.

### D-05 — No per-asset ledger or durable watch inventory; lost acknowledgements caused blind retransmission

- **Source:** `OpenTune/OpenTune/WatchSync/WSEEngineCoordinator.swift` (`reconcileOutstandingOnLaunch`, `handleTransferFinished`), `OpenTune/ListenifyWatch/Core/WatchSyncEngine/WSEWatchEngine.swift` (download list in `state.json`).
- **Root cause:** the sender kept a single `state.json`-backed view of transfers and never kept a per-asset ledger with independent preparation, transport, verification and installation states. If a receipt was lost, the transfer was simply reconciled as failed and resubmitted; receipts for unknown transfer identifiers were ignored.
- **Reproduction:** install an asset on the watch, drop the acknowledgement (e.g. watch out of range at the moment of receipt delivery), relaunch the iPhone app. The file is transferred again.
- **Impact:** repeated large transfers, unreliable accounting, and no way to answer “why is this song not on my watch?”.
- **Correction:** SQLite ledger (`asset_ledger`, `desired_assets`, `transport_jobs`, `transport_receipts`, `device_inventories`, `verification_jobs`, `asset_storage_records`), durable receipts, and paginated inventory digest reconciliation. The watch maintains an authoritative inventory of verified assets; the iPhone compares desired minus inventory and repairs its ledger for assets the inventory already proves (`WLREReconciliationEngine.ledgerRepairs`, `applyInventoryToLedger`).
- **Regression test:** `WLREReplicationProtocolTests.testLostAcknowledgementIsRepairedFromInventoryWithoutRetransmission` (asserts the asset is not submitted a second time), `WLREPlanningTests.testInventoryRepairsLedgerAfterLostAcknowledgementWithoutRetransmission`, `WLREPersistentStoreTests.testReceiptsAreIdempotentByReceiptID`.

### D-06 — Unknown storage capacity was treated as zero

- **Source:** `OpenTune/OpenTune/WatchSync/WSEStore.swift` (`WSELocalDevice.capabilities()` uses `measurement.availableBytes ?? 0`), `OpenTune/ListenifyWatch/Core/Capabilities/LWCapabilities.swift` (`availableStorage()` returns `0` when the query fails), and the legacy audio limit default of 4 GB with a 1–32 GB picker.
- **Root cause:** optional capacity results were flattened to `0`. A failed or unsupported capacity query became “no space”, and the iPhone's own capacity was not distinguished from the watch's.
- **Reproduction:** on a watch or simulator where `attributesOfFileSystem` / `volumeAvailableCapacityKey` returns nothing, the engine concludes there is zero space and stops scheduling.
- **Impact:** replication could stall forever on devices that had plenty of free space.
- **Correction:** `WLREStorageCapacityState` explicitly models `.known`, `.unknown`, `.temporarilyUnavailable` and `.insufficient`. The watch is the only source of its own capacity (`WLREWatchReceiver.makeStorageReport`, `probeAvailableBytes` returns `nil` on any failure or non-positive reading). Unknown capacity is a first-class answer (`WLREStorageReservationPlanner.decide` returns `.capacityUnknown`), for which the engine refreshes capacity information and retries with backoff instead of blocking. Storage is expressed as permanent audio, artwork, lyrics, database, staging, reservations, safety reserve (128 MB) and unknown system usage. No artificial song-count limit and no fixed 4 GB audio cap exist in WLRE.
- **Regression test:** `WLREPlanningTests.testUnknownCapacityIsExplicitAndNeverZero`, `testStoragePlannerRespectsSafetyReserveUsageAndReservations`, `WLREProtocolTests.testStorageMathNeverOverflows`.

### D-07 — Removing music and pruning downloads could delete a file during playback or disable automatic downloads

- **Source:** `OpenTune/OpenTune/WatchSync/WSEEngineCoordinator.swift` (`removeAllAudioFromWatch`), `OpenTune/ListenifyWatch/Core/WatchSyncEngine/WSEWatchEngine.swift` (`removeAudio`, `reconcileAudioSelection`, `applyOfflineSelection`).
- **Root cause:** `removeAllAudioFromWatch` cleared the user's automatic-download preferences as a side effect; the watch deleted legacy audio files without asking whether anything was playing; `applyOfflineSelection` treated an empty list as “no instruction”, so removing everything was ambiguous.
- **Reproduction:** play a downloaded song on the watch, then trigger removal from the iPhone. The file under the active `AVPlayer` could be deleted. Disabling automatic downloads through removal also changed the user's preference.
- **Impact:** playback interruption, loss of user settings, and user confusion between “automatic downloads off” and “delete my downloads”.
- **Correction:** removal is a durable `WLREControlMessage(.removeDownloadedMusic)` handled by the receiver. It deletes only that watch's installed audio, keeps library metadata and manifests, respects in-memory playback leases (`WLREPlaybackAssetLeaseManager`, set by `updatePlaybackLease(trackID:)`), reports deferred items, and never edits the preference. Re-download suppression is stored separately (`wlre.suppressedRevision`) until the library revision changes or the user chooses Download Now. Disabling Automatic Download Library preserves existing verified downloads.
- **Regression test:** `WLREProtocolTests.testPlaybackAssetLeasesProtectPlayingAssets`; the receiver's removal path (`removeAllDownloadedAssets`) skips leased assets and reports them in `deferredByPlaybackLease`.

### D-08 — Companion playback mode delegated even when a local file existed; local resolver ignored verified assets

- **Source:** `OpenTune/ListenifyWatch/App/LWAppCoordinator.swift` (`playSong`, `playPlaylist`, `playCollection`, `playLocalQueue`, `wirePlayback` → `localResolver` / `streamQueueResolver`), `OpenTune/ListenifyWatch/Core/Playback/LWPlaybackManager.swift` (`playLocal`, `playStream`).
- **Root cause:** `playSong` checked `playbackMode == .companion && isPaired` before trying local playback. `playLocalQueue` filtered only the legacy `downloadsByItemID`; `localResolver` only knew `engine.audioDownloads()`.
- **Reproduction:** pair the watch in the default Companion mode, install a WLRE asset, tap the song. The iPhone receives a play command instead of the watch playing its local file.
- **Impact:** the watch never behaved as an independent player; offline playback failed with the iPhone off.
- **Correction:** `playSong`, `playPlaylist` and `playCollection` try verified local playback first, in every mode; `playLocalQueue` accepts WLRE verified assets; `localResolver` and `streamQueueResolver` consult `WLREWatchReceiver.verifiedLocalFileURL(forTrack:)` before legacy downloads or streams and never fall back to remote playback when a local file exists.
- **Regression test:** `WLREProtocolTests.testOfflineResolverAlwaysPrefersVerifiedLocalFile`, `testOfflineResolverDoesNotStreamWhenLocalFileWasDeleted`. The coordinator ordering is covered by static review; it needs a simulator/device UI test (see Testing doc).

### D-09 — Incoming temporary file lifecycle and background task completion were not durable

- **Source:** `OpenTune/ListenifyWatch/Core/WatchSyncEngine/WSEWatchSession.swift` (`session(_:didReceive: file)`, `WSEWatchBackgroundCoordinator.completeReadyTasks`).
- **Root cause:** the legacy handler moved files through `WSEWatchIncomingBox` and dispatched processing to the main queue, but `didReceive file` never called `notifyBackgroundCoordinator()`. Completion of `WKWatchConnectivityRefreshBackgroundTask` was gated only on `hasContentPending` and `engine.isBusy`, so a refresh task could be completed before asynchronous processing of a just-received file began, and the system could suspend the app with the file only half-handled.
- **Reproduction:** receive files during a background WatchConnectivity refresh on a sleeping watch; the task completes early while the main actor has not yet persisted the verification work.
- **Impact:** lost or partially processed incoming files after background execution ends.
- **Correction:** the watch `WCSession` delegate stages WLRE files synchronously (`WLREIncomingStager.stageSynchronously(sourceURL:envelopeData:)` — move/copy + JSON sidecar written before the callback returns; no hashing or database work there). A WLRE pending counter (`hasPendingWLRE`) is incremented before dispatch and decremented only when main-actor processing calls its completion. `completeReadyTasks` requires `!hasContentPending && !hasPendingWLRE && !isEngineBusy()`; `isEngineBusy` now includes `WLREWatchReceiver.isBusy`. `notifyBackgroundCoordinator()` is called after `didReceive file`, after every pending decrement and after verification/commit work. Crash windows are closed by sidecars and recovery (see Recovery guide).
- **Regression test:** `WLREStagingTests.testStagingMovesFileAndWritesSidecarBeforeReturning`, `testRecoveryDetectsOrphanSidecarAndUnjournaledFile`, `testDuplicateStagingOfSameOperationIsHarmless`. Background task completion itself requires a watchOS runtime test.

### D-10 — Whole-library in-memory snapshot, fixed page cap and JSON rewrite per page

- **Source:** `OpenTune/WatchIntegration/Sources/WatchSyncEngine/WSESnapshot.swift` (`maximumSnapshotSegments = 512`, compressed whole snapshot), `WSEEngineCoordinator` snapshot loop.
- **Root cause:** the legacy snapshot was built as one compressed object with a fixed segment cap, and watch state was rewritten as one JSON document.
- **Reproduction:** a library large enough to exceed the segment cap or memory budget on a watch SE.
- **Impact:** snapshots could not represent arbitrarily large libraries, and an interrupted write could corrupt all state.
- **Correction:** Manifest V2 is a versioned root plus independently transferable pages. Pages are bounded by serialized size (target 96 KB, hard cap 250 records) and sealed with an individual SHA-256 digest; the root carries a digest over the canonical page index and a desired-asset digest. The watch persists each page separately, accepts arbitrary order, tolerates duplicates and requests only missing pages. Durable state lives in SQLite with transactions, not a rewritten JSON document. The legacy snapshot path remains for metadata backwards compatibility but no longer gates audio.
- **Regression test:** `WLREManifestTests.testPagesHaveDeterministicEncoding`, `testTenThousandTrackLibrary`, `testFiftyThousandTrackLibrary`, `testTamperedPageIsRejected`, `testPageValidationRejectsWrongManifestRevisionAndDigest`; `WLREPersistentStoreTests.testTransactionRollsBackOnFailure`.

### D-11 — Legacy watch sync owned a second, competing notion of background work and could not distinguish “not yet received” from “nothing to do”

- **Source:** `OpenTune/ListenifyWatch/Core/WatchSyncEngine/WSEWatchEngine.swift` (`isBusy`, `handleConnection`, `applyOfflineSelection`), `WSEWatchBackgroundCoordinator`.
- **Root cause:** `WSEWatchEngine.isBusy` did not include WLRE processing; legacy `applyOfflineSelection` ignored empty selections; background work was tied to legacy processing only.
- **Reproduction:** WLRE receives envelopes/files while the legacy engine is idle; a refresh task completes while WLRE work is pending.
- **Impact:** premature background completion; ambiguous empty-selection semantics.
- **Correction:** `LWAppCoordinator.start()` sets `isEngineBusy` to `(engine.isBusy) || WLREWatchReceiver.shared.isBusy`; the session tracks WLRE pending work separately; `WLREControlMessage` has explicit actions (remove, pause, resume, report storage, refresh inventory, verify library, prune unreferenced assets) so there is no “empty means nothing” ambiguity for the replication protocol.
- **Regression test:** `WLREProtocolTests.testValidEnvelopePassesValidation` / `testEnvelopeRejectsUnknownPayloadKind`; control semantics are covered by the receiver path and documented in the Protocol doc. Needs runtime verification.

### D-12 — Path/URL identity could not deduplicate identical audio, and metadata inputs were not treated as untrusted

- **Source:** legacy download naming (`itemID + checksum`), legacy file moves using the temporary file's extension and sender metadata.
- **Root cause:** physical files were named per logical download; the receiver trusted sender-side file extensions and identifiers.
- **Reproduction:** two tracks referencing the same audio source produced two files; crafted metadata with `../` or unknown extensions would be used to build file names.
- **Impact:** duplicate storage; unsafe file naming.
- **Correction:** content-addressed permanent storage `Audio/<sanitized sha256>.<ext>` with zero-padded reference counting per physical file; `WLREAssetIdentityResolver` builds stable asset identity from provider + canonical source id + format (never title, artist, position, signed URL, or file name), with version from explicit version or content digest. Incoming envelopes are validated (`WLRETransportEnvelope.validate`): protocol version, account, target device, operation identifier, payload kind, asset/version identifiers (no `/`, `\`, `..`, NUL, control characters, max 200 chars), digest format, byte counts, page indices, payload size. Received files are staged under an operation-derived name, and metadata never selects a destination path.
- **Regression test:** `WLREProtocolTests.testEnvelopeRejectsPathTraversalAndInvalidIdentifiers`, `testEnvelopeRejectsInvalidDigestAndNegativeByteCount`, `testEnvelopeRejectsOversizedInlinePayload`, `testSanitizedExtensionNeverAllowsTraversal`; `WLREManifestTests.testAssetIdentityIsStableAndContentAddressed`; `WLREPersistentStoreTests.testStorageRecordsDeduplicatePhysicalFilesAndDriveInventory`.

---

## 3. Suspected defects (not reproduced)

These were flagged during review but require a device, simulator, or instrumented build to confirm. They are handled defensively in the new design regardless.

### S-01 — `isReachable`-gated queuing (suspected)

- **Source:** legacy interactive paths in `WSESessionManager` (`sendMessage` / reachability checks) and the watch's `sendRawInteractive`.
- **Why it is suspected:** durable `sendDurable`/`sendContext` paths use `transferUserInfo`/`updateApplicationContext` correctly, but the legacy coordinator's retry logic is built around interactive acknowledgements, and some paths respond to a send failure by waiting for reachability before attempting again. Reachability is not required to queue `transferFile`/`transferUserInfo`.
- **Impact if confirmed:** transfers are not submitted while the watch screen is off or the iPhone app is suspended.
- **Defensive correction:** WLRE transport (`WLREWatchConnectivityTransport`) uses only `transferFile`, `transferUserInfo` and `updateApplicationContext`. `sendMessage` is not used anywhere in the replication path. Submission never checks reachability; only the existence of a persisted job and the adaptive window decide when a file is submitted. `WLRECoordinator` triggers reconciliation from background tasks, launch, pairing, receipts, inventory and debounced library revisions.
- **Verification needed:** physical-device sleeping-watch and locked-iPhone runs (see Testing doc, P-01…P-08).

### S-02 — Transfers submitted before the watch app is installed or after a watch change (suspected)

- **Source:** legacy `WSEEngineCoordinator.reconcileOutstandingOnLaunch`, pairing/target identity helpers.
- **Why it is suspected:** legacy jobs stored a device identifier, but the send path depended on `WCSession.isPaired`/`isWatchAppInstalled` state read at call time, and stale-device jobs were reconciled mostly by transfer identifier.
- **Impact if confirmed:** files addressed to an old watch or submitted before installation are dropped or mis-attributed.
- **Defensive correction:** every envelope carries `accountID` and `targetDeviceID`; the watch validates both against its own pairing identity and drops anything else before changing state. The engine binds sessions to account + paired device + pairing generation + library revision, checks `WCSession.isPaired`/`isWatchAppInstalled` before submitting, and records `deviceMismatch` as a classified failure without deleting the desired state. Watch replacement starts with an empty inventory; the old watch's inventory is never reused as proof.
- **Verification needed:** re-pair/erase-watch test on device.

### S-03 — Watch background handler not registered early enough on cold start (suspected)

- **Source:** `WatchAppDelegate` / `LWAppCoordinator.start()` in the watch app; existing `WKWatchConnectivityRefreshBackgroundTask` handling.
- **Why it is suspected:** the delegate calls `LWAppCoordinator.shared.start()` inside `handle(_ backgroundTasks:)`. Whether the engine finishes restoring pairing identity before WatchConnectivity delivers pending content depends on scheduling.
- **Impact if confirmed:** envelopes that arrive before identity configuration are rejected; files are staged but not verified until the next opportunity.
- **Defensive correction:** files received before configuration are still staged synchronously with a sidecar; receipts/envelopes that cannot be processed are simply not acknowledged, and the sender retries. `recoverOnLaunch` runs on the next start or connection change, recreates verification jobs from sidecars, and sends pending inventory/completion state. `WLREWatchReceiver.connectionChanged()` is called from `handleConnectionFacts`.
- **Verification needed:** cold background launch on a physical watch.

### S-04 — Main-thread hashing or database work on large libraries (suspected)

- **Source:** legacy `WSEEngineCoordinator` snapshot/compression paths and watch JSON state writes.
- **Why it is suspected:** some legacy paths build snapshots on the main actor; for very large libraries the cost grows with library size and could trigger the watchOS watchdog or delay delegate callbacks.
- **Impact if confirmed:** stalls during large syncs.
- **Defensive correction:** WLRE manifest building, commit assembly, SHA-256 hashing of staged files, verification and installed-asset validation run in `Task.detached` with bounded memory (incremental `CryptoKit` SHA256, `FileHandle` chunk reads). The synchronous part of the file delegate is limited to a move/copy and a small sidecar write.
- **Verification needed:** Instruments runs on device with a large library and large files.

### S-05 — Protected-data access while the watch is locked (suspected)

- **Source:** legacy file writes under Application Support without explicit protection-class review.
- **Why it is suspected:** default data protection may make files inaccessible while the device is locked before first unlock, depending on the watch's passcode state.
- **Impact if confirmed:** background verification fails while the watch is locked.
- **Defensive correction:** WLRE excludes replication storage from backups and performs all file operations inside the system-granted background execution opportunity; failures are classified as transient (file/database) failures and retried, never treated as permanent removal. File-protection class selection must be validated on hardware (documented as an open test in the Testing doc).
- **Verification needed:** locked-watch background transfer test.

### S-06 — Legacy duplicate-file race between `reconcileAudioSelection` and playback start (suspected)

- **Source:** `WSEWatchEngine.removeAudio` / `reconcileAudioSelection`, `LWPlaybackManager`.
- **Why it is suspected:** legacy code removes files directly without a playback lease; the window between selecting a track and `AVPlayerItem` construction could overlap with pruning.
- **Impact if confirmed:** rare playback failure.
- **Defensive correction:** WLRE holds an in-memory lease keyed by asset identifier for the track currently started by the player; pruning, removal, verification-driven deletion and replacement skip leased assets and report them. Leases are in-memory on purpose so no stale lease outlives the player process.
- **Verification needed:** UI test that starts playback while removal/prune runs.

### S-07 — Account switching while the watch has replicated content (suspected)

- **Source:** legacy watch `state.json` and `LWLibraryStore` persistence.
- **Why it is suspected:** the watch persisted a single library and pairing; switching accounts on the iPhone could leave old account data visible until overwritten.
- **Impact if confirmed:** cross-account content visibility.
- **Defensive correction:** every WLRE store, directory, preference and envelope is scoped to an account component (`WLREFilesystemLayout(accountID:)`, `Application Support/OpenTune/WatchReplication/Accounts/<sanitized account>/…`). Envelopes for another account fail validation before any state change. Watch playback resolves from the committed manifest of the current pairing.
- **Verification needed:** on-device account switch test.

### S-08 — Playback asset format edge cases on watchOS (suspected)

- **Source:** legacy resolver accepted arbitrary file extensions.
- **Why it is suspected:** watchOS AVFoundation supports a smaller set of containers/codecs than iOS; a file can exist and decode on iPhone but not play on watch.
- **Impact if confirmed:** “downloaded” track that cannot play.
- **Defensive correction:** the watch validates container playability with `AVURLAsset.load(.isPlayable)` before installation and rejects unsupported formats explicitly (`.unsupportedAudioFormat` receipt), and re-validates installed assets on Verify Downloaded Library. A format rejected by the watch is reported as unavailable, never counted as verified.
- **Verification needed:** format matrix on physical watch.

---

## 4. What was intentionally preserved

- Single authoritative `WCSession` delegate per process. `WSESessionManager` (iOS) and `WSEWatchSessionManager` (watch) remain the only delegates and own activation. WLRE is a client reached through handlers/properties added to those delegates.
- Legacy message keys (`wse.*`, LCW envelope) and routing are untouched; WLRE messages are recognised by their own `wlre.envelope` key before legacy keys are checked.
- Existing pairing, pairing code verification, account scope derivation, legacy library snapshot, playback controls, artwork/lyrics cache and Listenify Connect views remain in place.
- Existing SQLite/JSON storage was not dropped or migrated destructively. WLRE uses its own new database files (`replication.sqlite` per account on each node) and additive schema migrations (`schema_migrations`).
- Legacy downloads remain playable: the watch resolver checks WLRE verified assets first, then legacy `audioDownloads()`.

## 5. References

- Apple WatchConnectivity: <https://developer.apple.com/documentation/watchconnectivity>
- `WCSession`: <https://developer.apple.com/documentation/watchconnectivity/wcsession>
- Transferring data with WatchConnectivity: <https://developer.apple.com/documentation/watchconnectivity/transferring-data-with-watch-connectivity>
- `WCSessionFile.fileURL` lifecycle: <https://developer.apple.com/documentation/watchconnectivity/wcsessionfile/fileurl>
- `WKWatchConnectivityRefreshBackgroundTask`: <https://developer.apple.com/documentation/watchkit/wkwatchconnectivityrefreshbackgroundtask>
- Background tasks on watchOS: <https://developer.apple.com/documentation/watchkit/using-background-tasks>
- BackgroundTasks (iOS): <https://developer.apple.com/documentation/backgroundtasks>
- `URLSession`: <https://developer.apple.com/documentation/foundation/urlsession>
- AVFoundation: <https://developer.apple.com/documentation/avfoundation>
- `AVAudioSession`: <https://developer.apple.com/documentation/avfaudio/avaudiosession>
- CryptoKit: <https://developer.apple.com/documentation/cryptokit>
- FileManager: <https://developer.apple.com/documentation/foundation/filemanager>
