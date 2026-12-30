import XCTest
@testable import WatchLibraryReplication

final class WLREPlanningTests: XCTestCase {
    private func ledgerEntry(
        assetID: String = "a1",
        trackID: String = "t1",
        version: String = "1",
        eligibility: WLREAssetEligibility = .eligibleRemote,
        revision: Int64 = 7,
        sha: String? = nil,
        bytes: Int64? = 100,
        offline: Bool = false,
        failure: WLREFailureCategory? = nil
    ) -> WLREAssetLedgerEntry {
        var entry = WLREAssetLedgerEntry(
            assetID: assetID,
            trackID: trackID,
            accountID: WLREFixtures.accountID,
            targetDeviceID: WLREFixtures.watchID,
            desiredRevision: revision,
            assetVersion: version,
            eligibility: eligibility,
            expectedByteCount: bytes,
            expectedSHA256: sha ?? WLREFixtures.sha("audio-\(assetID)")
        )
        if offline {
            entry.reachedOffline(sha256: entry.expectedSHA256, byteCount: bytes)
        }
        if let failure {
            entry.lastErrorCode = failure.rawValue
            entry.lastErrorDomain = "wlre"
            entry.nextRetryDate = Date().addingTimeInterval(60)
            entry.attemptCount = 1
        }
        return entry
    }

    private func inventoryEntry(for entry: WLREAssetLedgerEntry) -> WLREInventoryEntry {
        WLREInventoryEntry(
            assetID: entry.assetID,
            assetVersion: entry.assetVersion,
            sha256: entry.expectedSHA256 ?? WLREFixtures.sha("audio-\(entry.assetID)"),
            byteCount: entry.expectedByteCount ?? 0
        )
    }

    // MARK: - Inventory reconciliation

    func testInventoryDigestIsCanonicalAndOrderIndependent() {
        let first = WLREInventoryEntry(assetID: "a1", assetVersion: "1", sha256: WLREFixtures.sha("1"), byteCount: 10)
        let second = WLREInventoryEntry(assetID: "a2", assetVersion: "1", sha256: WLREFixtures.sha("2"), byteCount: 20)
        XCTAssertEqual(
            WLREReconciliationEngine.inventoryDigest([first, second]),
            WLREReconciliationEngine.inventoryDigest([second, first])
        )
        var changed = second
        changed.sha256 = WLREFixtures.sha("other")
        XCTAssertNotEqual(
            WLREReconciliationEngine.inventoryDigest([first, second]),
            WLREReconciliationEngine.inventoryDigest([first, changed])
        )
    }

    func testMissingEligibleAssetsExcludesIneligibleAndMatchesByVersionDigestAndBytes() {
        let eligible = WLREAssetLedgerEntry(assetID: "a1", trackID: "t1", accountID: WLREFixtures.accountID, targetDeviceID: WLREFixtures.watchID, desiredRevision: 7, assetVersion: "1", eligibility: .eligibleRemote, expectedByteCount: 100, expectedSHA256: WLREFixtures.sha("a1"))
        let restricted = WLREAssetLedgerEntry(assetID: "a2", trackID: "t2", accountID: WLREFixtures.accountID, targetDeviceID: WLREFixtures.watchID, desiredRevision: 7, assetVersion: "1", eligibility: .protectedContent, expectedByteCount: 100, expectedSHA256: WLREFixtures.sha("a2"))
        let temporary = WLREAssetLedgerEntry(assetID: "a3", trackID: "t3", accountID: WLREFixtures.accountID, targetDeviceID: WLREFixtures.watchID, desiredRevision: 7, assetVersion: "1", eligibility: .temporarilyUnavailable, expectedByteCount: 100, expectedSHA256: WLREFixtures.sha("a3"))
        let desired = [eligible, restricted, temporary].map { asset in
            WLREDesiredAsset(assetID: asset.assetID, trackID: asset.trackID, assetVersion: asset.assetVersion, eligibility: asset.eligibility, expectedByteCount: asset.expectedByteCount, expectedSHA256: asset.expectedSHA256)
        }
        var missing = WLREReconciliationEngine.missingEligibleAssets(desired: desired, inventory: [])
        XCTAssertEqual(missing.map(\.assetID), ["a1"])

        var wrongVersion = inventoryEntry(for: eligible)
        wrongVersion.assetVersion = "2"
        XCTAssertEqual(WLREReconciliationEngine.missingEligibleAssets(desired: desired, inventory: [wrongVersion]).map(\.assetID), ["a1"])

        var wrongDigest = inventoryEntry(for: eligible)
        wrongDigest.sha256 = WLREFixtures.sha("different")
        XCTAssertEqual(WLREReconciliationEngine.missingEligibleAssets(desired: desired, inventory: [wrongDigest]).map(\.assetID), ["a1"])

        var wrongBytes = inventoryEntry(for: eligible)
        wrongBytes.byteCount = 99
        XCTAssertEqual(WLREReconciliationEngine.missingEligibleAssets(desired: desired, inventory: [wrongBytes]).map(\.assetID), ["a1"])

        XCTAssertTrue(WLREReconciliationEngine.missingEligibleAssets(desired: desired, inventory: [inventoryEntry(for: eligible)]).isEmpty)
    }

    func testInventoryRepairsLedgerAfterLostAcknowledgementWithoutRetransmission() {
        let entry = ledgerEntry()
        let lostAckLedger = [entry]
        let inventory = [inventoryEntry(for: entry)]
        XCTAssertEqual(WLREReconciliationEngine.ledgerRepairs(ledger: lostAckLedger, inventory: inventory).count, 1)
        XCTAssertEqual(WLREReconciliationEngine.ledgerRepairs(ledger: [entry], inventory: []).count, 0)

        // Without a verified inventory digest the ledger is not repaired.
        XCTAssertFalse(WLREReconciliationEngine.applyInventoryToLedger(ledger: lostAckLedger, inventory: inventory, inventoryDigestMatches: false).first!.isAvailableOfflineOnWatch)

        let repaired = WLREReconciliationEngine.applyInventoryToLedger(ledger: lostAckLedger, inventory: inventory, inventoryDigestMatches: true)
        XCTAssertTrue(repaired.first!.isAvailableOfflineOnWatch)
        XCTAssertEqual(repaired.first!.verificationState, .verified)
        XCTAssertEqual(repaired.first!.installationState, .availableOffline)
        XCTAssertEqual(repaired.first!.transportState, .completed)

        // Already-verified assets are never regressed by later inventory.
        let already = [ledgerEntry(offline: true)]
        XCTAssertTrue(WLREReconciliationEngine.ledgerRepairs(ledger: already, inventory: inventory).isEmpty)
    }

    // MARK: - Completion barrier

    private func completion(
        ledger: [WLREAssetLedgerEntry],
        inventory: [WLREInventoryEntry],
        digestMatches: Bool = true,
        discoveryComplete: Bool = true,
        manifestValidated: Bool = true,
        allPagesReceived: Bool = true,
        relationshipsCommitted: Bool = true,
        offlineIndexConsistent: Bool = true,
        storageBlockedCount: Int = 0
    ) -> WLRECompletionReport {
        WLREReconciliationEngine.completionReport(
            manifestID: UUID(),
            libraryRevision: WLREFixtures.revision,
            discoveryComplete: discoveryComplete,
            manifestValidated: manifestValidated,
            allPagesReceived: allPagesReceived,
            relationshipsCommitted: relationshipsCommitted,
            ledger: ledger,
            inventory: inventory,
            inventoryDigestMatches: digestMatches,
            offlineIndexConsistent: offlineIndexConsistent,
            storageBlockedCount: storageBlockedCount
        )
    }

    func testCompletionIsNeverReportedBeforeEveryEligibleAssetIsVerifiedOffline() {
        let entry = ledgerEntry()
        let pending = completion(ledger: [entry], inventory: [])
        XCTAssertEqual(pending.status, .incomplete)
        XCTAssertFalse(pending.allEligibleInstalled)
        XCTAssertFalse(pending.inventoryMatches)

        // Sender-side transport completion alone is not completion.
        var transported = entry
        transported.transportState = .completed
        transported.verificationState = .verified
        transported.installationState = .none
        XCTAssertFalse(transported.isAvailableOfflineOnWatch)
        XCTAssertEqual(completion(ledger: [transported], inventory: []).status, .incomplete)

        let done = completion(ledger: [entry], inventory: [inventoryEntry(for: entry)])
        XCTAssertEqual(done.status, .complete)
        XCTAssertTrue(done.allEligibleInstalled)
        XCTAssertTrue(done.allEligibleVerified)
        XCTAssertTrue(done.inventoryMatches)
        XCTAssertEqual(done.eligibleCount, 1)
        XCTAssertEqual(done.verifiedCount, 1)
    }

    func testCompletionRequiresEveryBarrierCondition() {
        let entry = ledgerEntry()
        let inventory = [inventoryEntry(for: entry)]
        XCTAssertEqual(completion(ledger: [entry], inventory: inventory, digestMatches: false).status, .incomplete)
        XCTAssertEqual(completion(ledger: [entry], inventory: inventory, discoveryComplete: false).status, .incomplete)
        XCTAssertEqual(completion(ledger: [entry], inventory: inventory, manifestValidated: false).status, .incomplete)
        XCTAssertEqual(completion(ledger: [entry], inventory: inventory, allPagesReceived: false).status, .incomplete)
        XCTAssertEqual(completion(ledger: [entry], inventory: inventory, relationshipsCommitted: false).status, .incomplete)
        XCTAssertEqual(completion(ledger: [entry], inventory: inventory, offlineIndexConsistent: false).status, .incomplete)
    }

    func testCompletionReportsRestrictedTracksSeparately() {
        let eligible = ledgerEntry(assetID: "a1")
        let restricted = ledgerEntry(assetID: "a2", eligibility: .protectedContent)
        let report = completion(ledger: [eligible, restricted], inventory: [inventoryEntry(for: eligible)])
        XCTAssertEqual(report.status, .completeWithUnavailable)
        XCTAssertEqual(report.eligibleCount, 1)
        XCTAssertEqual(report.unavailableCount, 1)
    }

    func testEmptyLibraryCompletes() {
        let report = completion(ledger: [], inventory: [])
        XCTAssertEqual(report.status, .complete)
        XCTAssertEqual(report.eligibleCount, 0)
        XCTAssertTrue(report.allEligibleInstalled)
    }

    func testUnresolvedFailuresBlockCompletionUntilResolved() {
        let failing = ledgerEntry(failure: .temporaryConnectivity)
        let report = completion(ledger: [failing], inventory: [])
        XCTAssertEqual(report.status, .incomplete)
        XCTAssertFalse(report.noUnresolvedFailures)

        let recovered = ledgerEntry(offline: true)
        XCTAssertEqual(completion(ledger: [recovered], inventory: [inventoryEntry(for: recovered)]).status, .complete)
    }

    func testOldRevisionEntriesDoNotSatisfyNewRevision() {
        let old = ledgerEntry(revision: WLREFixtures.revision - 1, offline: true)
        let report = completion(ledger: [old], inventory: [inventoryEntry(for: old)])
        XCTAssertEqual(report.status, .complete, "The old revision contributes no eligible entries to the new revision")

        let current = ledgerEntry(revision: WLREFixtures.revision)
        let mixed = completion(ledger: [old, current], inventory: [inventoryEntry(for: old)])
        XCTAssertEqual(mixed.status, .incomplete)
    }

    // MARK: - Retry policy

    func testRetryBackoffGrowsWithJitterAndNeverAbandons() {
        let category = WLREFailureCategory.temporaryConnectivity
        let base = WLRERetryPolicy.delay(for: category, attempts: 0, randomUnit: 0.5)
        let second = WLRERetryPolicy.delay(for: category, attempts: 1, randomUnit: 0.5)
        let tenth = WLRERetryPolicy.delay(for: category, attempts: 10, randomUnit: 0.5)
        XCTAssertGreaterThan(second, base)
        XCTAssertGreaterThanOrEqual(tenth, second)
        // No attempt cap silently drops work: delay is clamped, not zero.
        let farFuture = WLRERetryPolicy.delay(for: category, attempts: 500, randomUnit: 0.5)
        XCTAssertEqual(farFuture, WLRERetryPolicy.delay(for: category, attempts: 20, randomUnit: 0.5))
        XCTAssertGreaterThan(farFuture, 0)
        XCTAssertLessThanOrEqual(farFuture, category.maximumDelay * 1.2 + 0.001)
        // Jitter stays within the documented +/-20% envelope.
        let low = WLRERetryPolicy.delay(for: category, attempts: 2, randomUnit: 0)
        let high = WLRERetryPolicy.delay(for: category, attempts: 2, randomUnit: 1)
        XCTAssertLessThan(low, high)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertGreaterThan(WLRERetryPolicy.nextRetryDate(category: category, attempts: 1, now: now), now)
    }

    func testPermanentCategoriesAreNotTransient() {
        XCTAssertFalse(WLREFailureCategory.protectedContent.isTransient)
        XCTAssertFalse(WLREFailureCategory.unsupportedAudioFormat.isTransient)
        XCTAssertFalse(WLREFailureCategory.permanentContentRestriction.isTransient)
        XCTAssertTrue(WLREFailureCategory.temporaryConnectivity.isTransient)
        XCTAssertTrue(WLREFailureCategory.insufficientWatchStorage.isTransient)
        XCTAssertTrue(WLREFailureCategory.unknownStorageCapacity.isTransient)
        XCTAssertTrue(WLREFailureCategory.expiredSourceAuthorization.isTransient)
        for category in WLREFailureCategory.allCases {
            XCTAssertFalse(WLRERetryPolicy.recoveryAction(for: category).isEmpty)
        }
    }

    // MARK: - Storage protocol

    func testUnknownCapacityIsExplicitAndNeverZero() {
        let decision = WLREStorageReservationPlanner.decide(reserving: 500, watchReport: nil, senderReservedBytes: 0)
        XCTAssertEqual(decision, .capacityUnknown)
        let unknownReport = WLREStorageReport(state: .unknown)
        XCTAssertEqual(WLREStorageReservationPlanner.decide(reserving: 500, watchReport: unknownReport, senderReservedBytes: 0), .capacityUnknown)
        XCTAssertNil(unknownReport.usableBytesForNewAudio())
        let unavailable = WLREStorageReport(state: .temporarilyUnavailable)
        XCTAssertEqual(WLREStorageReservationPlanner.decide(reserving: 500, watchReport: unavailable, senderReservedBytes: 0), .capacityUnknown)
    }

    func testStoragePlannerRespectsSafetyReserveUsageAndReservations() {
        let report = WLREStorageReport(
            state: .known(availableBytes: 10_000),
            permanentAudioBytes: 2_000,
            artworkBytes: 500,
            lyricsBytes: 100,
            databaseBytes: 200,
            stagingBytes: 300
        )
        let reserve: Int64 = 1_000
        // usable = 10_000 - (2_000 + 500 + 100 + 300) - 1_000 = 6_100
        XCTAssertEqual(
            WLREStorageReservationPlanner.decide(reserving: 6_000, watchReport: report, senderReservedBytes: 0, safetyReserve: reserve),
            .allow(availableAfter: 100)
        )
        XCTAssertEqual(
            WLREStorageReservationPlanner.decide(reserving: 7_000, watchReport: report, senderReservedBytes: 0, safetyReserve: reserve),
            .waitForStorage(needed: 900, available: 6_100)
        )
        // The sender's active reservations reduce usable space.
        XCTAssertEqual(
            WLREStorageReservationPlanner.decide(reserving: 5_000, watchReport: report, senderReservedBytes: 2_000, safetyReserve: reserve),
            .waitForStorage(needed: 900, available: 4_100)
        )
        // An insufficient report from the watch is honored.
        let insufficient = WLREStorageReport(state: .insufficient(requiredBytes: 4_000))
        XCTAssertEqual(
            WLREStorageReservationPlanner.decide(reserving: 1_000, watchReport: insufficient, senderReservedBytes: 0),
            .waitForStorage(needed: 4_000, available: nil)
        )
    }

    // MARK: - Adaptive window

    func testAdaptiveWindowGrowsAfterSuccessesAndShrinksAfterFailures() {
        var window = WLREAdaptiveTransferWindow(maxOutstandingFiles: 4, maxOutstandingBytes: 1_000_000, floorFiles: 2, ceilingFiles: 8)
        for _ in 0..<3 { window.recordSuccess() }
        XCTAssertEqual(window.maxOutstandingFiles, 5)
        window.recordFailure()
        XCTAssertEqual(window.maxOutstandingFiles, 5)
        window.recordFailure()
        XCTAssertEqual(window.maxOutstandingFiles, 4)
        for _ in 0..<20 { window.recordFailure() }
        XCTAssertEqual(window.maxOutstandingFiles, 2, "Window never drops below the floor")
        for _ in 0..<40 { window.recordSuccess() }
        XCTAssertEqual(window.maxOutstandingFiles, 8, "Window never exceeds the ceiling")
    }

    func testAdaptiveWindowDecisions() {
        let window = WLREAdaptiveTransferWindow(maxOutstandingFiles: 2, maxOutstandingBytes: 1_000, floorFiles: 1, ceilingFiles: 4)
        XCTAssertEqual(window.decide(outstandingFiles: 0, outstandingBytes: 0, nextByteCount: 500), .allow)
        XCTAssertEqual(window.decide(outstandingFiles: 2, outstandingBytes: 0, nextByteCount: 10), .waitForWindow)
        XCTAssertEqual(window.decide(outstandingFiles: 1, outstandingBytes: 900, nextByteCount: 200), .waitForWindow)
        XCTAssertEqual(window.decide(outstandingFiles: 0, outstandingBytes: 0, nextByteCount: 5_000), .allow, "A single asset larger than the byte window is not permanently blocked")
        XCTAssertEqual(window.decide(outstandingFiles: 0, outstandingBytes: 0, nextByteCount: 10, constrained: true), .constrained)
        let constrained = WLREAdaptiveTransferWindow(maxOutstandingFiles: 8, maxOutstandingBytes: 1_000_000, floorFiles: 1, ceilingFiles: 16)
        XCTAssertEqual(constrained.effectiveFileLimit(constrained: true), WLREConstants.defaultWindowFilesConstrained)
    }

    // MARK: - Single flight and state machine

    func testSingleFlightGateCoalescesConcurrentRequestsWithoutLosingTriggers() {
        var gate = WLRESingleFlightGate()
        XCTAssertTrue(gate.begin(trigger: "launch"))
        XCTAssertFalse(gate.begin(trigger: "inventory"))
        XCTAssertTrue(gate.pendingRequest)
        XCTAssertTrue(gate.begin(trigger: "receipt"))
        XCTAssertTrue(gate.finish(), "A pending request must run another pass")
        XCTAssertTrue(gate.isRunning)
        XCTAssertFalse(gate.pendingRequest)
        XCTAssertFalse(gate.begin(trigger: "receipt"))
        XCTAssertTrue(gate.finish())
        XCTAssertFalse(gate.finish())
        XCTAssertFalse(gate.isRunning)
    }

    func testSessionStateMachineTransitions() {
        var machine = WLRESessionStateMachine()
        XCTAssertEqual(machine.state, .idle)
        XCTAssertTrue(machine.apply(.start))
        XCTAssertEqual(machine.state, .validating)
        XCTAssertTrue(machine.apply(.validated))
        XCTAssertEqual(machine.state, .discoveringLibrary)
        XCTAssertTrue(machine.apply(.manifestBuilt))
        XCTAssertEqual(machine.state, .sendingManifest)
        XCTAssertTrue(machine.apply(.storageBlocked))
        XCTAssertEqual(machine.state, .blockedByStorage)
        XCTAssertFalse(machine.apply(.transfersSubmitted), "Blocked state ignores transfer events")
        XCTAssertTrue(machine.apply(.storageAvailable))
        XCTAssertEqual(machine.state, .reconcilingInventory)
        XCTAssertTrue(machine.apply(.paused))
        XCTAssertEqual(machine.state, .paused)
        XCTAssertTrue(machine.apply(.resumed))
        XCTAssertTrue(machine.apply(.completionConfirmed))
        XCTAssertEqual(machine.state, .complete)
        XCTAssertTrue(machine.apply(.failure))
        XCTAssertEqual(machine.state, .complete, "A completed session is not regressed by a late failure")
        XCTAssertLessThanOrEqual(machine.history.count, 64)
    }

    func testEnumerationGuardDetectsRepeatedCursorsAndNoProgress() throws {
        var guardState = WLREEnumerationGuard()
        let snapshot = UUID()
        try guardState.accept(WLRELibraryEnumerationPage(
            snapshotID: snapshot,
            cursor: "c1",
            records: [WLRELibraryEntityRecord(entityType: .track, entityID: "t1")],
            discoveredTrackCount: 1,
            discoveredAssetCount: 0,
            isComplete: false
        ))
        XCTAssertThrowsError(try guardState.accept(WLRELibraryEnumerationPage(snapshotID: snapshot, cursor: "c1", records: [], discoveredTrackCount: 1, discoveredAssetCount: 0, isComplete: false))) { error in
            XCTAssertEqual(error as? WLREEnumerationError, .repeatedCursor("c1"))
        }
        // An incomplete page without a cursor is invalid.
        XCTAssertThrowsError(try guardState.accept(WLRELibraryEnumerationPage(snapshotID: snapshot, cursor: nil, records: [], discoveredTrackCount: 1, discoveredAssetCount: 0, isComplete: false)))
        // Four consecutive empty pages with fresh cursors are no progress.
        for index in 0..<3 {
            XCTAssertNoThrow(try guardState.accept(WLRELibraryEnumerationPage(snapshotID: snapshot, cursor: "empty-\(index)", records: [], discoveredTrackCount: 1, discoveredAssetCount: 0, isComplete: false)))
        }
        XCTAssertThrowsError(try guardState.accept(WLRELibraryEnumerationPage(snapshotID: snapshot, cursor: "empty-3", records: [], discoveredTrackCount: 1, discoveredAssetCount: 0, isComplete: false))) { error in
            XCTAssertEqual(error as? WLREEnumerationError, .noProgress)
        }
        // A page marked complete needs no cursor and never throws.
        XCTAssertNoThrow(try guardState.accept(WLRELibraryEnumerationPage(snapshotID: snapshot, cursor: nil, records: [], discoveredTrackCount: 1, discoveredAssetCount: 0, isComplete: true)))
        XCTAssertEqual(guardState.discoveredRecords, 1)
    }
}
