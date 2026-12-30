import XCTest
@testable import WatchLibraryReplication

final class WLREPersistentStoreTests: XCTestCase {
    private var directory: URL!
    private var store: WLREPersistentStore!

    override func setUpWithError() throws {
        directory = try WLREFixtures.makeTemporaryDirectory("wlre-store")
        store = try WLREPersistentStore(url: directory.appendingPathComponent("replication.sqlite"), createDirectories: true)
    }

    override func tearDownWithError() throws {
        store?.close()
        store = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func sampleRecords() -> [WLRELibraryEntityRecord] {
        [
            WLRELibraryEntityRecord(entityType: .track, entityID: "t1", title: "One", artist: "A", album: "First", durationMs: 1000, trackID: "t1"),
            WLRELibraryEntityRecord(entityType: .audioAsset, entityID: "a1", trackID: "t1", assetID: "a1", assetVersion: "1", assetFormat: "m4a", eligibility: .eligibleRemote, byteCount: 100, sha256: WLREFixtures.sha("one")),
            WLRELibraryEntityRecord(entityType: .playlist, entityID: "p1", title: "Mix"),
            WLRELibraryEntityRecord(entityType: .playlistEntry, entityID: "p1|0|t1", parentID: "p1", position: 0, trackID: "t1", playlists: ["p1"]),
        ]
    }

    func testSchemaIsCreatedAndReopeningIsIdempotent() throws {
        store.setValue("persisted", forKey: "wlre.test.key")
        store.close()
        let reopened = try WLREPersistentStore(url: directory.appendingPathComponent("replication.sqlite"), createDirectories: true)
        XCTAssertEqual(reopened.value(forKey: "wlre.test.key"), "persisted")
        XCTAssertEqual(WLREPersistentStore.currentSchemaVersion, 1)
        store = reopened
    }

    func testEnvelopeMetadataRoundTripInKeyValueStore() {
        store.setValue("value", forKey: "k")
        XCTAssertEqual(store.value(forKey: "k"), "value")
        store.setValue(nil, forKey: "k")
        XCTAssertNil(store.value(forKey: "k"))
        store.setInt(42, forKey: "n")
        XCTAssertEqual(store.intValue(forKey: "n"), 42)
        XCTAssertNil(store.intValue(forKey: "missing"))
    }

    func testTransactionRollsBackOnFailure() {
        struct Boom: Error {}
        store.setValue("before", forKey: "tx.key")
        XCTAssertThrowsError(try store.transaction {
            store.setValue("inside", forKey: "tx.key")
            throw Boom()
        })
        XCTAssertEqual(store.value(forKey: "tx.key"), "before")
        XCTAssertNoThrow(try store.transaction {
            store.setValue("committed", forKey: "tx.key")
        })
        XCTAssertEqual(store.value(forKey: "tx.key"), "committed")
    }

    func testManifestPersistenceAndPageReceipts() throws {
        let manifestID = UUID()
        // Whole-second timestamp round-trips exactly through millisecond storage.
        let builder = WLREManifestBuilder(manifestID: manifestID, accountID: WLREFixtures.accountID, targetDeviceID: WLREFixtures.watchID, libraryRevision: 3, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        var pages: [(WLREManifestPage, Data)] = []
        for record in WLREFixtures.records(trackCount: 400) {
            try builder.append(record) { page, data in pages.append((page, data)) }
        }
        let root = try builder.finish { page, data in pages.append((page, data)) }
        try store.saveManifestRoot(root)
        XCTAssertEqual(store.fetchManifestRoot(manifestID: manifestID), root)
        XCTAssertEqual(store.latestManifestRoot(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID), root)
        XCTAssertNil(store.manifestCompletedAt(manifestID: manifestID))

        for (page, data) in pages {
            try store.saveManifestPage(page, payload: data)
        }
        XCTAssertEqual(Set(store.manifestPageIndices(manifestID: manifestID)), Set(pages.map { $0.0.pageIndex }))
        XCTAssertEqual(store.manifestPageIndices(manifestID: manifestID).count, pages.count)
        for (page, data) in pages {
            XCTAssertEqual(store.fetchManifestPagePayload(manifestID: manifestID, pageIndex: page.pageIndex), data)
            try store.recordManifestPageReceipt(manifestID: manifestID, pageIndex: page.pageIndex, deviceID: WLREFixtures.watchID, stage: "verified", digest: page.digest)
            XCTAssertEqual(store.manifestPageReceiptStage(manifestID: manifestID, pageIndex: page.pageIndex, deviceID: WLREFixtures.watchID), "verified")
        }
        try store.markManifestCompleted(manifestID: manifestID, at: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertNotNil(store.manifestCompletedAt(manifestID: manifestID))
    }

    func testLibraryEntitiesAndDesiredAssetsReplacePerRevision() throws {
        let records = sampleRecords()
        let root = WLREManifestRoot(
            manifestID: UUID(),
            accountID: WLREFixtures.accountID,
            targetDeviceID: WLREFixtures.watchID,
            libraryRevision: 4,
            createdAt: Date(),
            expectedEntityCount: records.count,
            expectedUniqueAssetCount: 1,
            expectedPlaylistCount: 1,
            expectedPageCount: 1,
            expectedEligibleAudioBytes: 100,
            pageIndex: [],
            rootDigest: WLREFixtures.sha("root"),
            desiredAssetDigest: WLREFixtures.sha("desired")
        )
        try store.saveManifestRoot(root)
        try store.replaceLibraryEntities(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, revision: 4, entities: records, manifestID: root.manifestID, eligibleBytes: 100)
        XCTAssertEqual(store.committedLibraryRevision(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID), 4)
        XCTAssertEqual(store.libraryEntities(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, revision: 4).count, records.count)

        let desired = WLREManifestAssembler.desiredAssets(from: records)
        try store.replaceDesiredAssets(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, revision: 4, assets: desired)
        XCTAssertEqual(store.desiredAssets(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, revision: 4), desired)

        // A new revision replaces desired assets; the old revision is gone.
        try store.replaceDesiredAssets(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, revision: 5, assets: Array(desired.prefix(0)))
        XCTAssertTrue(store.desiredAssets(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, revision: 5).isEmpty)
        XCTAssertTrue(store.desiredAssets(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, revision: 4).isEmpty)
    }

    func testReceiptsAreIdempotentByReceiptID() throws {
        let receipt = WLREReceipt(
            operationID: UUID(),
            manifestID: UUID(),
            assetID: "a1",
            assetVersion: "1",
            deviceID: WLREFixtures.watchID,
            accountID: WLREFixtures.accountID,
            stage: .availableOffline,
            actualByteCount: 100,
            verifiedSHA256: WLREFixtures.sha("one")
        )
        XCTAssertTrue(try store.insertReceipt(receipt))
        XCTAssertFalse(try store.insertReceipt(receipt), "Duplicate receipt delivery must be ignored")
        XCTAssertEqual(store.fetchReceipts(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).count, 1)
        XCTAssertEqual(store.fetchReceipts(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "a1").count, 1)
        XCTAssertTrue(store.fetchReceipts(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "other").isEmpty)
    }

    func testVerificationJobsLifecycle() throws {
        let operationID = UUID()
        var job = WLREVerificationJob(
            accountID: WLREFixtures.accountID,
            deviceID: WLREFixtures.watchID,
            assetID: "a1",
            assetVersion: "1",
            stagedFilePath: "/tmp/a1.m4a",
            operationID: operationID,
            manifestID: UUID(),
            expectedByteCount: 100,
            expectedSHA256: WLREFixtures.sha("one")
        )
        try store.saveVerificationJob(job)
        XCTAssertEqual(store.verificationJobs(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).count, 1)
        job.state = .failed
        job.failureCategory = .checksumMismatch
        job.failureMessage = "checksumMismatch"
        job.attempts = 1
        try store.saveVerificationJob(job)
        let fetched = try XCTUnwrap(store.verificationJobs(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).first)
        XCTAssertEqual(fetched.state, .failed)
        XCTAssertEqual(fetched.failureCategory, .checksumMismatch)
        XCTAssertEqual(fetched.operationID, operationID)
        store.deleteVerificationJob(jobID: job.jobID)
        XCTAssertTrue(store.verificationJobs(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).isEmpty)
    }

    func testStorageRecordsDeduplicatePhysicalFilesAndDriveInventory() throws {
        let digest = WLREFixtures.sha("same-bytes")
        let first = WLREAssetStorageRecord(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "a1", assetVersion: "1", fileName: "\(digest).m4a", byteCount: 10, sha256: digest)
        let second = WLREAssetStorageRecord(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "a2", assetVersion: "1", fileName: "\(digest).m4a", byteCount: 10, sha256: digest)
        try store.saveAssetStorageRecord(first)
        try store.saveAssetStorageRecord(second)
        XCTAssertEqual(store.assetStorageRecords(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).count, 2)
        XCTAssertEqual(store.assetStorageRecordsReferencing(fileName: "\(digest).m4a", accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).count, 2)

        let entry = WLREInventoryEntry(assetID: "a1", assetVersion: "1", sha256: digest, byteCount: 10)
        try store.upsertInventoryEntry(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, entry: entry)
        try store.upsertInventoryEntry(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, entry: entry)
        XCTAssertEqual(store.inventoryEntries(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID), [entry])

        let entries = [entry]
        let inventoryDigest = WLREReconciliationEngine.inventoryDigest(entries)
        try store.replaceInventory(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, entries: entries, manifestID: nil, libraryRevision: 1, digest: inventoryDigest)
        XCTAssertEqual(store.inventoryMeta(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID)?.digest, inventoryDigest)
        XCTAssertEqual(store.inventoryMeta(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID)?.entryCount, 1)

        store.deleteInventoryEntry(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "a1", assetVersion: "1")
        XCTAssertTrue(store.inventoryEntries(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).isEmpty)

        store.deleteAssetStorageRecord(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "a1", assetVersion: "1")
        XCTAssertEqual(store.assetStorageRecordsReferencing(fileName: "\(digest).m4a", accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).count, 1)
        XCTAssertNil(store.assetStorageRecord(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "a1", assetVersion: "1"))
    }

    func testStorageReservationsExpireAndRelease() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let operationID = UUID()
        let reservation = WLREStorageReservation(
            accountID: WLREFixtures.accountID,
            deviceID: WLREFixtures.watchID,
            operationID: operationID,
            assetID: "a1",
            assetVersion: "1",
            reservedBytes: 500,
            createdAt: now,
            expiresAt: now.addingTimeInterval(3600)
        )
        try store.createReservation(reservation)
        XCTAssertEqual(store.reservedBytes(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, now: now), 500)
        XCTAssertEqual(store.activeReservations(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, now: now).count, 1)

        // Expired reservations no longer count and are reconciled away.
        let later = now.addingTimeInterval(7200)
        XCTAssertEqual(store.reservedBytes(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, now: later), 0)
        XCTAssertEqual(store.expireReservations(now: later), 1)
        XCTAssertTrue(store.activeReservations(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, now: later).isEmpty)

        try store.createReservation(reservation)
        store.releaseReservations(operationID: operationID, accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID)
        XCTAssertEqual(store.reservedBytes(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, now: now), 0)
    }

    func testReconciliationJobsRecoveryRecordsAndEvents() {
        let jobID = store.beginReconciliationJob(trigger: "automaticLibraryDownload", accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID)
        store.finishReconciliationJob(jobID, state: "completed")
        let records = store.recoveryOperations(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID)
        XCTAssertTrue(records.isEmpty)

        store.recordRecovery(kind: "staleReservation", detail: "op", outcome: "released", accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, resolved: true)
        XCTAssertEqual(store.recoveryOperations(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).count, 1)

        store.appendEvent(category: "asset", name: "asset.preparation.completed", correlationID: "m1", assetID: "a1", operationID: "op1", number: 10, text: "ok")
        let events = store.events(assetID: "a1")
        XCTAssertEqual(events.first?.name, "asset.preparation.completed")
        XCTAssertEqual(events.first?.operationID, "op1")
        XCTAssertFalse(store.recentEvents(limit: 10).isEmpty)
        store.pruneEvents(now: Date().addingTimeInterval(WLREConstants.eventJournalMaximumAge + 3600))
        XCTAssertTrue(store.events(assetID: "a1").isEmpty)
    }

    func testLedgerPersistenceSeparatesLifecycleStates() throws {
        var entry = WLREAssetLedgerEntry(
            assetID: "a1",
            trackID: "t1",
            accountID: WLREFixtures.accountID,
            targetDeviceID: WLREFixtures.watchID,
            desiredRevision: 2,
            assetVersion: "1",
            eligibility: .eligibleRemote,
            expectedByteCount: 100,
            expectedSHA256: WLREFixtures.sha("one")
        )
        try store.saveLedger(entry)
        XCTAssertEqual(store.fetchLedger(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "a1")?.transportState, .none)
        entry.transportState = .completed
        entry.verificationState = .failed
        entry.lastErrorCode = "checksumMismatch"
        try store.saveLedger(entry)
        let fetched = try XCTUnwrap(store.fetchLedger(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "a1"))
        XCTAssertEqual(fetched.transportState, .completed)
        XCTAssertEqual(fetched.verificationState, .failed)
        XCTAssertFalse(fetched.isAvailableOfflineOnWatch)
        XCTAssertEqual(store.fetchLedger(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID).count, 1)
    }

    func testWrongAccountIsIsolated() throws {
        try store.saveAssetStorageRecord(WLREAssetStorageRecord(accountID: WLREFixtures.accountID, deviceID: WLREFixtures.watchID, assetID: "a1", assetVersion: "1", fileName: "f.m4a", byteCount: 1, sha256: WLREFixtures.sha("x")))
        XCTAssertTrue(store.assetStorageRecords(accountID: "other", deviceID: WLREFixtures.watchID).isEmpty)
        XCTAssertTrue(store.assetStorageRecords(accountID: WLREFixtures.accountID, deviceID: "other-watch").isEmpty)
    }
}
