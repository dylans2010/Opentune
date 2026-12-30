# Watch Library Replication Database

**Implementation:** `OpenTune/WatchIntegration/Sources/WatchLibraryReplication/WLREPersistentStore.swift`
**Engine:** SQLite 3 (`import SQLite3`), one database file per account and node: `Application Support/OpenTune/WatchReplication/Accounts/<sanitized account>/Database/replication.sqlite`.

Both the iPhone and the Apple Watch run the same store class. Each node has its own database; neither node reads the other's file. State is exchanged only through the replication protocol.

---

## 1. Reliability properties

- **WAL journal mode**, `PRAGMA foreign_keys = ON`, synchronous commits (`PRAGMA synchronous = FULL`), busy timeout, and one recursive lock serialising all access. The store can be shared between the main actor and detached tasks (`@unchecked Sendable`).
- **Explicit transactions** through `transaction { … }` with nesting depth tracking (savepoints / nested BEGIN handling). A thrown error rolls the transaction back. Multi-statement state transitions (library commit, inventory replacement, desired asset replacement) are written inside transactions so a crash or failure cannot leave half a logical state (for example, rows deleted without the replacement rows being inserted).
- **Additive schema migrations** tracked in `schema_migrations`. `currentSchemaVersion = 1`; opening an existing database runs only migrations newer than the stored version. No existing user database is dropped. The database is not the legacy `state.json` or any other pre-existing Listenify database.
- **Bounded growth:** events are pruned to `WLREConstants.eventJournalMaximumRows` (5 000) and `eventJournalMaximumAge` (14 days) via `pruneEvents(now:)`; receipts older than `receiptRetention` (14 days) are pruned by `pruneReceipts(olderThan:)`; expired reservations are reconciled by `expireReservations(now:)`; old manifest roots are trimmed with `pruneManifestRoots(accountID:deviceID:keeping:)` (default `retainedLibraryRevisions = 3`).
- **No UserDefaults queue:** UserDefaults holds only lightweight preferences (`wlre.preferences.v1.<scope>.<device>`). Every queue, job, ledger, receipt, inventory and reservation lives in this database.

Key-value storage (`kv_store(key, value, updated_at)`) is used for small durable markers such as the committed library revision and manifest id, inventory cache, the sender's current library revision/fingerprint, last watch storage report, watch commit report, completion receipt, suppression revision, and per-page pending inventory blobs. These are caches of facts that are also derivable from tables or re-requested from the other node; they are not the transfer queue.

---

## 2. Schema (version 1, 25 tables)

| Table | Purpose | Key columns |
|---|---|---|
| `schema_migrations` | Applied schema versions | `version`, `applied_at` |
| `replication_sessions` | Session bound to account/device/pairing generation | `session_id`, `account_id`, `device_id`, `pairing_generation`, `library_revision`, `state`, timestamps |
| `library_revisions` | Known library revisions per account/device | `account_id`, `device_id`, `library_revision`, `manifest_id`, `state`, timestamps |
| `library_entities` | Manifest graph entities of a committed revision (watch: independent library DB) | `account_id`, `device_id`, `library_revision`, `entity_type`, `entity_id`, `parent_id`, `position`, metadata, `track_id`, `asset_id`, `asset_version`, `asset_format`, `eligibility`, `byte_count`, `sha256`, `track_ids`, `playlists`, timestamps |
| `manifest_roots` | Persisted manifest roots (sender builds, watch receives) | `manifest_id`, `account_id`, `device_id`, `library_revision`, `root_digest`, `expected_*`, `page_index` JSON, `desired_asset_digest`, `created_at`, `completed_at` |
| `manifest_pages` | Sealed page payloads + page metadata | `manifest_id`, `page_index`, `entity_type`, `record_count`, `digest`, `payload`, `byte_count`, `received_at` |
| `manifest_page_receipts` | Per-page stage per device | `manifest_id`, `page_index`, `device_id`, `stage`, `digest`, `updated_at` |
| `desired_assets` | Desired asset rows for the current revision (per track) | `account_id`, `device_id`, `asset_id`, `track_id`, `asset_version`, `eligibility`, `expected_byte_count`, `expected_sha256`, `format`, `source_key` |
| `asset_dependencies` | Asset → dependent tracks/entities graph | `account_id`, `device_id`, `asset_id`, `asset_version`, `dependent_id`, `dependent_type` |
| `asset_preparation_jobs` | Persistent preparation operations | `job_id`, `account_id`, `device_id`, `track_id`, `asset_id`, state, attempts, error, timestamps |
| `asset_ledger` | Per-asset replication ledger (sender side) | `account_id`, `device_id`, `asset_id`, `asset_version`, `track_id`, `desired_revision`, `eligibility`, `preparation_state`, `transport_state`, `verification_state`, `installation_state`, `expected_byte_count`, `received_byte_count`, `expected_sha256`, `verified_sha256`, `source_file_path`, `destination_file_path`, `attempt_count`, `last_error_domain`, `last_error_code`, `next_retry_date`, `format`, `created_at`, `updated_at`, `verified_at` |
| `asset_storage_records` | Verified installed file per asset on the watch | `account_id`, `device_id`, `asset_id`, `asset_version`, `file_name`, `byte_count`, `sha256`, `installed_at`, `verified_at` |
| `asset_reference_counts` | Physical file reference counting | `account_id`, `device_id`, `file_name`, `ref_count`, `byte_count`, `updated_at` |
| `transport_jobs` | Durable submission jobs | `operation_id`, `dedup_key` (unique), `account_id`, `device_id`, `kind`, `manifest_id`, `page_index`, `asset_id`, `asset_version`, `payload_kind`, `state`, `attempts`, `next_retry_date`, `last_error_*`, `created_at`, `updated_at`, `finished_at` |
| `transport_attempts` | Append-only attempt log per operation | `operation_id`, `attempt`, `outcome`, `error_domain`, `error_code`, `message`, `at` |
| `transport_receipts` | Independent receipts from the watch (idempotent by `receipt_id`) | `receipt_id`, `operation_id`, `replication_session_id`, `manifest_id`, `asset_id`, `asset_version`, `device_id`, `account_id`, `stage`, `actual_byte_count`, `verified_sha256`, `failure_category`, `failure_message`, `committed_revision`, `created_at`, `received_at` |
| `verification_jobs` | Watch: staged files awaiting verification | `job_id`, `account_id`, `device_id`, `asset_id`, `asset_version`, `staged_file_path`, `operation_id`, `manifest_id`, `expected_byte_count`, `expected_sha256`, `state`, `attempts`, `next_attempt_at`, `failure_category`, `failure_message`, `created_at`, `updated_at` |
| `verification_receipts` | Watch-side stage journal for verification/installation | `receipt_id`, `account_id`, `device_id`, `asset_id`, `asset_version`, `operation_id`, `stage`, `recorded_at` |
| `storage_reservations` | Logical byte reservations with expiry | `reservation_id`, `account_id`, `device_id`, `operation_id`, `asset_id`, `asset_version`, `reserved_bytes`, `state`, `created_at`, `expires_at` |
| `device_inventories` | Authoritative verified inventory (watch) / cached comparison table | `account_id`, `device_id`, `asset_id`, `asset_version`, `sha256`, `byte_count`, `updated_at` |
| `device_inventory_meta` | Inventory digest and counts | `account_id`, `device_id`, `digest`, `library_revision`, `manifest_id`, `entry_count`, `updated_at` |
| `reconciliation_jobs` | One row per reconciliation pass | `job_id`, `trigger`, `account_id`, `device_id`, `state`, `error_category`, `started_at`, `finished_at` |
| `recovery_operations` | Recovery inconsistencies and outcomes | `id`, `kind`, `detail`, `outcome`, `account_id`, `device_id`, `resolved`, `created_at` |
| `asset_reference_counts` | see above | |
| `replication_events` | Structured event journal with correlation ids | `id`, `timestamp`, `category`, `name`, `correlation_id`, `asset_id`, `operation_id`, `number`, `text` |
| `kv_store` | Small durable markers/caches | `key`, `value`, `updated_at` |

Six secondary indexes accelerate the hot lookups (desired assets per account/device/revision, ledger per account/device, transport jobs by dedup key, receipts per account/device/asset, inventory per account/device, events by asset id).

Column types follow SQLite affinities: identifiers as `TEXT`, counts/bytes as `INTEGER` (64-bit), timestamps as `REAL` milliseconds since 1970 (deterministic, locale independent), JSON blobs for structured fields (`page_index`, `playlists`, `track_ids`).

---

## 3. Per-asset replication ledger

`WLREAssetLedgerEntry` (table `asset_ledger`) separates the lifecycle into four independent states plus eligibility:

- `preparationState`: `none`, `pending`, `resolvingSource`, `downloading`, `verifyingSource`, `prepared`, `unavailable`, `failed`.
- `transportState`: `none`, `queued`, `submitted`, `completed`, `failed`, `cancelled`.
- `verificationState`: `none`, `pending`, `verified`, `failed`.
- `installationState`: `none`, `installed`, `availableOffline`, `rejected`.
- `isAvailableOfflineOnWatch` is true only when `installationState == .availableOffline` (with verified state), never because transport completed.

Fields: `assetID`, `trackID`, `accountID`, `targetDeviceID`, `desiredRevision`, `assetVersion`, `eligibility`, the four states, `expectedByteCount`, `receivedByteCount`, `expectedSHA256`, `verifiedSHA256`, `sourceFilePath`, `destinationFilePath`, `attemptCount`, `lastErrorDomain`, `lastErrorCode`, `nextRetryDate`, `format`, `createdAt`, `updatedAt`, `verifiedAt`. `reachedOffline(sha256:byteCount:at:)` is the single transition that marks an asset verified and available offline, clearing errors and retry dates.

Consequences supported by the schema: an asset can be transferred but fail verification (transport completed, verification failed); verified but not committed to the watch library (receipt received, commit pending/incomplete); installed but its acknowledgement lost (watch inventory holds it, sender ledger not yet marked; repaired by inventory without retransmission); or temporarily failed with a retry date while remaining desired.

`ledgerSummary(accountID:deviceID:revision:)` aggregates counts by stage for progress and completion reporting: total, eligible, prepared, submitted, durably received, verified, installed/offline, awaiting preparation/transport/verification, temporarily unavailable, restricted, storage-blocked, bytes downloaded, bytes remaining.

---

## 4. Manifest and library persistence

Sender side:

- Building a manifest persists each sealed page (`saveManifestPage`) and the root (`saveManifestRoot`) so a crash mid-build leaves no half-referenced manifest at the watch; the sender rebuilds idempotently for the same revision fingerprint/manifest id.
- `recordManifestPageReceipt` records the sender's own built/queued state; watch receipts for pages arrive as part of the commit/inventory flow rather than per page.
- `replaceLibraryEntities` stores the enumerated graph for the revision (off-main computed) and drops older revisions beyond retention.

Watch side:

- Root + pages are stored on receipt (`manifest_roots`, `manifest_pages` with raw canonical payload bytes so re-validation after restart is exact).
- `markManifestCompleted(manifestID:at:)` marks the commit; `manifestCompletedAt(manifestID:)` lets the receiver avoid re-committing the same manifest on duplicate root delivery.
- `replaceLibraryEntities(... revision: entities: manifestID: eligibleBytes:)` replaces the committed library rows for that revision and prunes superseded revisions beyond `retainedLibraryRevisions` in one transaction.
- `replaceDesiredAssets(... revision: assets:)` replaces desired asset rows. The previous revision's rows are removed when a new revision commits; installed storage records are retained until `pruneUnreferencedAssets` decides (by asset id + version and playback lease) whether to delete a physical file.
- `committedLibraryRevision(accountID:deviceID:)` returns the highest committed revision; `libraryEntities(accountID:deviceID:revision:)` and `desiredAssets(...)` read the watch's independent library database for browsing and offline resolution.
- `asset_dependencies` and `asset_reference_counts` support dependency tracking and physical-file reference counting: two storage records may name the same content-addressed file; the file is deleted only when no record references it and no playback lease protects it.

---

## 5. Transaction and crash-consistency boundaries

| Operation | Transaction / journal |
|---|---|
| Watch page import | raw page bytes written to `Journals/page-<manifestID>-<index>.json` first; DB insert of page + receipt in one transaction; journal removed after commit; launch recovery re-imports leftover journals |
| Watch library commit | `replaceLibraryEntities` + `replaceDesiredAssets` + `markManifestCompleted` executed sequentially, each transactional and idempotent; if interrupted, the next pass re-runs from persisted pages because the commit marker is absent |
| Incoming file | file moved into `Staging/` + `<operationID>.journal.json` sidecar written synchronously before delegate return; verification job inserted in SQLite; crash between file and DB row is repaired by launch recovery scanning sidecars |
| Verification install | intent sidecar `Recovery/<jobID>.install.json` written before moving the verified file; permanent file moved/copied to content-addressed destination; storage record + inventory entry saved in SQLite; intent removed; crash after move before DB commit is repaired from intent on launch (file exists with expected size → record recreated) |
| Receipt processing | `insertReceipt` (unique `receipt_id`) then ledger update + `saveLedger`; duplicate receipts return false before any ledger change |
| Transport submission | job persisted (`saveTransportJob` with unique `dedup_key`) before `transferFile`; attempt recorded after; recovery correlates `outstandingFileTransfers` by operation id |
| Inventory replacement | `replaceInventory` deletes and inserts inventory rows and updates `device_inventory_meta` in one transaction |
| Reservation creation/release | single statements with expiry; `expireReservations` reconciles stale rows |
| KV marker updates | single upsert statements |

SQLite and the filesystem do not share a transaction; every cross-boundary operation is ordered so that the durable file write happens first and a recovery journal bridges the database commit.

---

## 6. Store API surface

`schemaVersion`, `url`, `init(url:createDirectories:)`, `init(inMemory:)`, `close()`, `transaction(_:)`.

Sessions/ledger/manifest: `saveSession`, `fetchSession`, `saveLedger`, `fetchLedger(…assetID:)`, `fetchLedger(accountID:deviceID:)`, `ledgerSummary`, `replaceDesiredAssets`, `desiredAssets`, `saveManifestRoot`, `fetchManifestRoot`, `latestManifestRoot`, `saveManifestPage`, `fetchManifestPagePayload`, `manifestPageIndices`, `deleteManifestPages`, `recordManifestPageReceipt`, `manifestPageReceiptStage`, `markManifestCompleted`, `manifestCompletedAt`, `pruneManifestRoots`, `replaceLibraryEntities`, `libraryEntities`, `committedLibraryRevision`.

Transport: `saveTransportJob`, `fetchTransportJob(operationID:)`, `fetchTransportJob(dedupKey:)`, `fetchTransportJobs`, `deleteTransportJob`, `pruneCompletedTransportJobs(olderThan:)`, `recordTransportAttempt`, `transportAttemptCount`.

Receipts/inventory/assets: `insertReceipt` (Bool: true when newly inserted), `fetchReceipts`, `pruneReceipts`, `replaceInventory`, `upsertInventoryEntry`, `inventoryEntries`, `inventoryMeta`, `deleteInventoryEntry`, `saveAssetStorageRecord`, `assetStorageRecord`, `assetStorageRecords`, `deleteAssetStorageRecord`, `assetStorageRecordsReferencing(fileName:…)`.

Verification/reservations/recovery: `saveVerificationJob`, `verificationJobs`, `deleteVerificationJob`, `createReservation`, `releaseReservations`, `reservedBytes`, `expireReservations`, `activeReservations`, `beginReconciliationJob`, `finishReconciliationJob`, `recordRecovery`, `recoveryOperations`, `appendEvent`, `recentEvents`, `events(assetID:)`, `pruneEvents`, `setValue`/`value(forKey:)`, `setInt`/`intValue(forKey:)`.

---

## 7. Tests

`OpenTune/WatchIntegration/Tests/WatchLibraryReplicationTests/WLREPersistentStoreTests.swift` covers schema creation and idempotent reopen, KV round trips, transaction rollback and commit, manifest root/page/receipt persistence and completion marker, per-revision library-entity and desired-asset replacement, receipt idempotency, verification job lifecycle, content-addressed storage records and reference lookup, inventory upsert/replace/meta/delete, reservation accounting/expiry/release, reconciliation jobs, recovery records, event journal append/prune, ledger lifecycle persistence, and account/device isolation.

These tests use in-memory SQLite (`WLREPersistentStore(inMemory: true)`) or temporary directories and do not touch user data. They were written but not executed in this environment (no Swift toolchain); see the Testing and Implementation report documents.
