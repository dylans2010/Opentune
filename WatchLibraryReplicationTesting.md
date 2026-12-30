# Watch Library Replication Testing

**Status in this environment:** test code was written and reviewed statically, but **no test was executed**, no app was built, and no simulator or physical device was run. The environment has no Xcode, Swift toolchain, iOS/watchOS SDK, simulators, or attached devices (`swift`, `xcodebuild`, `xcodegen` are unavailable). Every result below is therefore “written / not yet run”. Nothing in this document should be read as a passed test.

Test layers are deliberately separated:

1. Unit tests (shared protocol core).
2. Mock-transport protocol integration tests (deterministic two-node harness).
3. Simulator tests (app + watch UI with the DEBUG simulator link).
4. Physical-device tests (mandatory for production acceptance; real WatchConnectivity and background execution).

---

## 1. Unit tests (watchOS-independent, SwiftPM target `WatchLibraryReplication`)

Location: `OpenTune/WatchIntegration/Tests/WatchLibraryReplicationTests/`
Target wiring: `OpenTune/WatchIntegration/Package.swift` adds target `WatchLibraryReplication` (path `Sources/WatchLibraryReplication`) and test target `WatchLibraryReplicationTests` (depends on `WatchLibraryReplication`). Run on macOS with `cd OpenTune/WatchIntegration && swift test` (not run here).

### 1.1 `WLREProtocolTests.swift`

| Test | Verifies |
|---|---|
| `testValidEnvelopePassesValidation` | Valid envelope passes; kind/protocol version read back |
| `testEnvelopeRejectsUnsupportedProtocolVersion` | Future protocol version rejected |
| `testEnvelopeRejectsWrongAccountAndDevice` | Account mismatch and stale target device rejected |
| `testEnvelopeRejectsPathTraversalAndInvalidIdentifiers` | `../` in assetID/assetVersion rejected |
| `testEnvelopeRejectsInvalidDigestAndNegativeByteCount` | Digest format and negative sizes rejected |
| `testEnvelopeRejectsUnknownPayloadKind` | Unknown payload kind → `kind == nil`, validation throws |
| `testEnvelopeRejectsOversizedInlinePayload` | Inline payload above 240 000 B rejected |
| `testEnvelopeRejectsNegativePageIndex` | Negative page indices rejected |
| `testEnvelopeCodecRoundTripAndPropertyListCompatibility` | Data round trip; user-info dictionary and file metadata are valid property lists; envelope recovered from metadata |
| `testSanitizedExtensionNeverAllowsTraversal` | Extensions sanitized; traversal/empty/overlong → `bin` |
| `testIdentifierValidator` | Allowed alphabet, length, separators, control characters, sanitized component |
| `testStorageMathNeverOverflows` | Overflow-safe add/sum clamping, negative inputs ignored |
| `testOfflineResolverAlwaysPrefersVerifiedLocalFile` | Local file wins even with network/iPhone available; unknown track unavailable |
| `testOfflineResolverDoesNotStreamWhenLocalFileWasDeleted` | Deleted file never silently becomes a stream |
| `testPlaybackAssetLeasesProtectPlayingAssets` | Lease refcount via tokens; releaseAll; empty afterwards |
| `testPlaybackValidatorDetectsMissingAndSizeMismatch` | Valid, size mismatch, digest mismatch, missing file |

### 1.2 `WLREManifestTests.swift`

| Test | Verifies |
|---|---|
| `testEmptyLibraryProducesValidRootWithoutPages` | 0-track library: no pages, zero counts, valid root, no missing pages, no desired assets |
| `testSingleTrackManifest` | 1-track manifest round trip and validation |
| `testPaginationForSmallLibrariesWithPlaylists` | 10 and 100 tracks with playlists and shared assets: page caps (≤ 250 records), unique page indices, page validation against root, full accounting, duplicate asset references collapse to one desired asset while tracks remain separate |
| `testPagesHaveDeterministicEncoding` | Same records + manifest id produce identical root and page bytes |
| `testBuilderSkipsDuplicateRecords` | Duplicate entity records skipped by canonical key |
| `testTenThousandTrackLibrary` | 10 000 logical tracks streamed in chunks: page validation per page, counts, unique asset count with dedupe, playlist entries, root validation |
| `testFiftyThousandTrackLibrary` | 50 000 logical tracks: same properties at larger scale, no song-count limit |
| `testTamperedPageIsRejected` | Digest tampering and record-count tampering fail validation |
| `testPageValidationRejectsWrongManifestRevisionAndDigest` | Wrong manifest id, revision and expected digest rejected |
| `testRootValidationRejectsOtherAccountOrDevice` | Root scope checks |
| `testRootDigestChangesWhenAnyRootFieldChanges` | Root digest/validation sensitive to revision change |
| `testAssetIdentityIsStableAndContentAddressed` | Identity stable across format normalization; changes with provider/source/format; content digest changes version not asset id |
| `testDesiredAssetDigestIsOrderIndependent` | Reversed record order gives identical desired asset digest and root digest |
| `testManifestBuilderRejectsAppendAfterFinish` | Builder finalisation is strict |

Note on the large tests: “50 000 logical tracks” uses generated metadata and in-memory records with a bounded chunked builder; it validates pagination, digest and accounting logic, not physical storage or memory on a watch. Physical transfer volume is tested separately on hardware (§4).

### 1.3 `WLREPersistentStoreTests.swift`

| Test | Verifies |
|---|---|
| `testSchemaIsCreatedAndReopeningIsIdempotent` | Database creation, persistence across reopen, version |
| `testEnvelopeMetadataRoundTripInKeyValueStore` | KV set/get/delete/int |
| `testTransactionRollsBackOnFailure` | Thrown error inside `transaction` rolls back; committed transaction persists |
| `testManifestPersistenceAndPageReceipts` | Root/pages/payloads/page indices/receipts/completion marker |
| `testLibraryEntitiesAndDesiredAssetsReplacePerRevision` | Library entities and desired assets per revision; replacement clears old desired rows |
| `testReceiptsAreIdempotentByReceiptID` | Duplicate receipt insert returns false; fetch by asset |
| `testVerificationJobsLifecycle` | Save/update/fetch/delete verification job with state, category, attempts |
| `testStorageRecordsDeduplicatePhysicalFilesAndDriveInventory` | Two asset records referencing one file; referencing lookup; inventory upsert idempotency; replace inventory + meta; delete entry/record |
| `testStorageReservationsExpireAndRelease` | Reserved bytes, expiration, active list, release by operation |
| `testReconciliationJobsRecoveryRecordsAndEvents` | Reconciliation job begin/finish, recovery records, event append/query/prune |
| `testLedgerPersistenceSeparatesLifecycleStates` | Transport completed + verification failed is not offline; states persist |
| `testWrongAccountIsIsolated` | Account/device scoping of storage records |

### 1.4 `WLREPlanningTests.swift`

| Test | Verifies |
|---|---|
| `testInventoryDigestIsCanonicalAndOrderIndependent` | Canonical digest; changes with content |
| `testMissingEligibleAssetsExcludesIneligibleAndMatchesByVersionDigestAndBytes` | Only eligible assets; version/digest/bytes must match |
| `testInventoryRepairsLedgerAfterLostAcknowledgementWithoutRetransmission` | Repair only with digest match; reaches offline without transport; no regression of already-offline assets |
| `testCompletionIsNeverReportedBeforeEveryEligibleAssetIsVerifiedOffline` | Transport completion alone is incomplete; inventory proof completes |
| `testCompletionRequiresEveryBarrierCondition` | Each barrier flag independently blocks completion |
| `testCompletionReportsRestrictedTracksSeparately` | `completeWithUnavailable`, counts |
| `testEmptyLibraryCompletes` | Empty library completes |
| `testUnresolvedFailuresBlockCompletionUntilResolved` | Pending failure blocks; resolved entry completes |
| `testOldRevisionEntriesDoNotSatisfyNewRevision` | Ledger filtered by revision |
| `testRetryBackoffGrowsWithJitterAndNeverAbandons` | Growth, clamp, no attempt cap to zero, jitter bounds, next retry in future |
| `testPermanentCategoriesAreNotTransient` | Transient vs permanent classification; recovery action non-empty for every category |
| `testUnknownCapacityIsExplicitAndNeverZero` | nil report, `.unknown`, `.temporarilyUnavailable` → `.capacityUnknown`; usable bytes nil |
| `testStoragePlannerRespectsSafetyReserveUsageAndReservations` | Exact usable arithmetic; reserve; reservations; insufficient report |
| `testAdaptiveWindowGrowsAfterSuccessesAndShrinksAfterFailures` | Growth at 3 successes, shrink at 2 failures, floor and ceiling |
| `testAdaptiveWindowDecisions` | File/byte window, single oversized asset allowed when window empty, constrained mode |
| `testSingleFlightGateCoalescesConcurrentRequestsWithoutLosingTriggers` | Pending request produces a follow-up pass |
| `testSessionStateMachineTransitions` | Valid transitions, blocked/paused/complete behavior, history bound |
| `testEnumerationGuardDetectsRepeatedCursorsAndNoProgress` | Repeated cursor, nil cursor, no-progress, complete page without cursor |

### 1.5 `WLREStagingAndReplicationTests.swift` — staging tests

| Test | Verifies |
|---|---|
| `testStagingMovesFileAndWritesSidecarBeforeReturning` | Source moved, bytes intact, sidecar/journal present with operation/asset/account/device/sha/byte metadata, pending list, `journalEntry` lookup |
| `testDuplicateStagingOfSameOperationIsHarmless` | Same operation staged twice → one file, one journal |
| `testRecoveryDetectsOrphanSidecarAndUnjournaledFile` | Missing staged file → orphan sidecar; raw file detected without journal |
| `testRemoveJournalAndStagedFile` | Cleanup helpers |
| `testUnreadableEnvelopeMetadataStillStagesWithoutTrustedIdentity` | Malformed metadata yields untrusted journal (no kind/account), file staged for rejection/removal |

---

## 2. Mock-transport protocol integration tests

`WLREReplicationHarness` in `WLREStagingAndReplicationTests.swift` is a deterministic in-process two-node protocol harness. The sender and watch each own their own `WLREPersistentStore` (in-memory). It uses the real shared core: `WLREManifestBuilder`, `WLREManifestAssembler`, `WLRETransportEnvelope.validate`, `WLREPersistentStore`, `WLREReconciliationEngine`, `WLRERetryPolicy`, `WLREIdentityResolver`. It **is not** a WatchConnectivity simulator and does not exercise WCSession transport, background tasks, AVFoundation or file I/O; those need simulator/device tests.

### Fault injection controls

- Drop a file delivery N times for an asset (`.dropFiles`), corrupt bytes once (`.corruptFiles`), deliver a duplicate file (`.duplicateFiles`).
- Drop a page delivery N times by index (`.dropPageIndices`), duplicate a page (`.duplicatePages`).
- Drop a receipt for an asset (`.dropReceipts`).
- Reorder pages (enqueue root last / pages reversed), deliver pages before root.
- Lost-ack repair: inventory digest + pages repair ledger without retransmission.
- Ledger retry backoff: failed asset waits for `nextRetryDate`, then is resubmitted after `clearRetryDate`.
- Server-side protocol validation rejects wrong account / stale watch.
- Incremental revision with new tracks (existing verified assets stay offline, only new assets submitted).

(Storage exhaustion / unknown capacity are covered at planner level in `WLREPlanningTests`; the harness takes a `storageAllows` closure on `enqueueMissingAssets` but no dedicated harness test blocks and then releases storage — that scenario is specified for simulator/device testing and is a gap in the automated harness, noted in the Implementation report.)

### Tests

| Test | Fault / scenario | Expected result |
|---|---|---|
| `testCompleteReplicationWithIndependentWatchConfirmation` | None (25 tracks) | Watch commits, all assets installed, inventory digest matches, completion barrier passes, commit report received, 25 offline ledger entries |
| `testEmptyLibraryCompletesWithoutAnyFileTransfer` | 0 tracks | Committed, zero file submissions, complete |
| `testSingleTrackLibrary` | 1 track | Complete, exactly one file submission |
| `testPagesDeliveredOutOfOrderAndDuplicatedStillCommit` | 600 tracks (multi-page); pages before root (dropped), duplicate page 0, then normal delivery | No commit without root; commit with all pages once, duplicates harmless |
| `testSinglePageDeliveredTwiceDoesNotDuplicateRecords` | Duplicate page 0 | Desired assets not duplicated |
| `testLostAcknowledgementIsRepairedFromInventoryWithoutRetransmission` | Lost `availableOffline` receipt + duplicate file delivery for one asset | Exactly one submission; ledger repaired from inventory digest; complete without retransmission |
| `testLostPageIsRequestedIndividuallyAndResent` | Page 1 dropped once | Watch requests only page 1; page 0 not resent; commits after resend |
| `testCorruptedAssetIsRejectedThenRecoveredByRetransmission` | One corrupted delivery | `checksumMismatch` rejection receipt; no verified digest; backoff blocks immediate resubmit; after retry date resubmitted once and succeeds; complete |
| `testFileDeliveryDroppedIsRetriedWithoutSilentDisappearance` | File dropped once | Asset remains desired and not offline; resubmitted; complete |
| `testStaleDeviceEnvelopeIsRejectedBeforeAnyStateChanges` | Wrong device/account envelopes | Validation throws; watch state unchanged |
| `testNewRevisionOnlyTransfersNewlyRequiredAssets` | Library grows from 10 to 12 tracks after first revision complete | Existing 10 stay offline in new revision; only 2 new files submitted; complete |
| `testLargeLibraryReplicationAccounting` | 1 000 tracks through the harness | Complete, 1 000 verified, 1 000 submissions, no asset submitted more than once |

Fault-injection coverage checklist from the specification:

| Spec fault | Covered by |
|---|---|
| Delayed file delivery | Harness ordering + `dropFiles` deferral; real delays need simulator/device |
| Duplicate file delivery | `testLostAcknowledgementIsRepairedFromInventoryWithoutRetransmission`, `testSinglePageDeliveredTwice…` |
| Out-of-order delivery | `testPagesDeliveredOutOfOrderAndDuplicatedStillCommit` |
| Missing manifest pages | `testLostPageIsRequestedIndividuallyAndResent` |
| Duplicate manifest pages | `testSinglePageDeliveredTwiceDoesNotDuplicateRecords` |
| Lost acknowledgements | `testLostAcknowledgementIsRepairedFromInventoryWithoutRetransmission` |
| Delayed acknowledgements | Receipt applied later than transfer; partial |
| Corrupted audio | `testCorruptedAssetIsRejectedThenRecoveredByRetransmission` |
| Incorrect byte counts | Implicit in corruption/validation tests; envelope validation test |
| Incorrect checksums | `testCorruptedAssetIsRejectedThenRecoveredByRetransmission`, manifest tamper tests |
| Interrupted source preparation | Not automated; preparation state machine requires download manager (device/simulator) |
| Expired source URLs | Classifier/retry-policy level only; end-to-end requires download manager |
| Storage exhaustion | Planner unit tests; harness `storageAllows` not driven in a dedicated test (gap) |
| Unknown storage capacity | `testUnknownCapacityIsExplicitAndNeverZero` |
| Database write failures | Store rollback test + install-intent logic; not injected inside harness |
| Termination between operations | Crash-consistency matrix in Recovery guide; staging sidecar tests; end-to-end kill tests need simulator/device |
| Account switching | Envelope rejection test; full UI/account switch test on device |
| Device switching | Envelope rejection test; full re-pair test on device |
| Library changes during replication | `testNewRevisionOnlyTransfersNewlyRequiredAssets` |

---

## 3. Simulator tests (not run)

Apple documents that real `WCSession` transfer APIs are unavailable/unpaired in Simulator. The project therefore carries a DEBUG-only localhost simulator link (`WSESimulatorLink`), used by `WSEWatchSessionManager` only under `#if DEBUG && targetEnvironment(simulator)`. The watch test build was extended so WLRE envelopes/files flow through the same handlers in the simulator:

- Envelopes are decoded/validated/routed like real user info.
- Files are written to a temporary file and passed through `WLREIncomingStager.shared.stageSynchronously`, giving the same staging sidecar and verification path as a `WCSessionFile`.

Planned simulator procedure:

1. Boot an iOS simulator and a paired watchOS simulator; build and launch both apps (Debug).
2. Create a mock library using valid generated audio fixtures (short AAC/M4A files) rather than remote URLs.
3. Use the macro UI: Listenify Connect → paired Apple Watch → Library Downloads. Confirm the toggle is present, defaults to enabled, description text matches, and that disabling it is preserved across relaunch.
4. Start Download Now and confirm: manifest generated, library browsing updates, assets appear as verified offline only after install, statuses and counts move from persisted state, zero/manifest/progress values are not fabricated.
5. Exercise: pause, resume, remove (with confirmation and suppression), verify library, refresh inventory, retry failed downloads, storage sheet.
6. Play a downloaded playlist on the watch simulator with the iPhone app terminated; skip, seek, shuffle; relaunch the watch app and confirm local resolution.
7. Confirm the DEBUG diagnostics screen shows session/reachability/pending/outstanding counts, manifest/page counts, ledger summary, recovery operations and recent events; exercise Reconcile Now, Refresh Inventory, Verify Local Assets, Retry Recoverable Failures, Export report, and fault simulations.

Simulator transport success must **not** be reported as physical-device background transfer success.

---

## 4. Physical-device tests (mandatory before production acceptance; not run)

Required setup: a paired iPhone and Apple Watch, release-like build (not only debugger-attached), known library containing offline, remote-eligible, local-imported, duplicate-content, multi-playlist and restricted/unsupported tracks, including at least one unusually large file.

| ID | Scenario | Procedure | Pass criteria |
|---|---|---|---|
| P-01 | Foreground baseline | Pair, create known library, enable Automatic Download Library (default on), Download Now, keep apps foreground | Every eligible track verified offline; counts equal; completion headline only after watch confirmation |
| P-02 | Sleeping watch | Start replication, turn display off, do not open Listenify, allow system delivery | Inventory shows all eligible assets verified without the app being kept open |
| P-03 | Sleep Focus | Enable Sleep Focus, display off, leave watch | Background delivery proceeds when the system grants opportunities |
| P-04 | iPhone suspension | Queue transfers, leave the iOS app, lock iPhone | Submitted transfers continue to be delivered; remaining work resumes on next opportunity |
| P-05 | Connectivity interruption | Disconnect devices mid-transfer, restore | Missing work resumes; no duplicate offline claims; complete afterwards |
| P-06 | Watch restart | Restart the watch during an incomplete transfer | After restart, staged/jobs recovered, remaining assets install, no completed asset lost |
| P-07 | iPhone restart | Restart the iPhone during an incomplete transfer | Jobs reconciled with outstanding transfers; no blind duplicate flood; completes later |
| P-08 | Storage pressure | (a) sufficient, (b) insufficient, (c) unknown capacity, then free capacity | (a) completes; (b) verified downloads/metadata kept, remaining assets reported storage-blocked, not complete, resumes automatically when capacity frees; (c) shown as unknown, never zero, retries and eventually proceeds |
| P-09 | Independent offline playback | Complete replication, power off iPhone, disable watch network (keep audio route), open Listenify on watch | Browse library/playlists offline; play playlist; skip; seek; shuffle; repeat; lock display; background audio continues; playback never delegates to iPhone |
| P-10 | Bluetooth route changes | While playing replicated audio, connect and disconnect Bluetooth headphones | Playback continues correctly on supported routes; no crash or stall |
| P-11 | Incremental replication | Reconnect iPhone, add songs, rename a playlist, add a track to a playlist, save an album | Only newly required audio transfers; existing assets not retransferred; playlist order/metadata updated |
| P-12 | Watch replacement | Pair a different watch / erase and re-pair | New watch reconciled independently from empty inventory; old watch's inventory not used; stale envelopes rejected |
| P-13 | Account switch | Switch account while watch holds replicated content | Old-account replication suspended; old content not shown/played under new account; no cross-account envelope accepted |
| P-14 | Pause/resume/disable/remove | Exercise each control from the iPhone | Pause stops new work and keeps verified music; resume schedules only missing; disable preserves downloads; remove deletes only watch audio (lease-aware), keeps metadata, suppresses immediate re-download until Download Now/new revision |
| P-15 | Large real transfer | Realistic audio volume within watch capacity (e.g. several hundred MB / large single file) | Bounded window behaves; memory stays bounded; completion only after all verified; measured memory/CPU/storage recorded |
| P-16 | Locked watch / protection | Background delivery while watch locked and passcode set | Processing succeeds or is retried; no permanent loss |
| P-17 | Background expiration | Trigger a pass exceeding the watch opportunity / BGTask expiration | Work persists; next opportunity resumes; no corruption |

Record actual measurements (memory, CPU, duration, transfer window behaviour, storage) before making any performance claims; this change makes none.

---

## 5. Static checks performed in this environment

Because no compiler exists here, the following were the only automated checks actually executed:

- String/comment-aware delimiter balance (braces, brackets, parentheses) across 31 new/modified Swift files: 0 problems.
- Cross-check that every `store.<member>` used by engine/coordinator/receiver files exists as a public member of `WLREPersistentStore`: 0 unknown members.
- Cross-check that every referenced `WLRE*` type name used by the new files resolves to a declared type in the shared core or local files: 0 unresolved (after accounting for local types and nested types).
- `OpenTune/Info.plist` parsed as XML after adding the two background identifiers.
- `OpenTune/OpenTune.xcodeproj/project.pbxproj` brace/parenthesis balance and presence checks for the 17 added file references and 26 build-file entries.
- `project.yml` and `Package.swift` edits reviewed by reading the resulting sections.

These checks cannot replace compilation, type checking or runtime testing.

---

## 6. Regression protection tests still required

- Existing WatchSyncEngine tests (`WatchSyncEngineTests`) and WatchIntegration tests must still pass on macOS (`swift test` in `OpenTune/WatchIntegration`), and the app targets must build for iOS and watchOS.
- Legacy pairing, snapshot sync, playback, artwork/lyrics caching, Listenify Connect UI and macOS sync smoke tests on device.
- Confirm no duplicate symbol names collide across the shared core, iOS and watch files when compiled in the same module per target (static name scan found none, but the compiler is authoritative).
