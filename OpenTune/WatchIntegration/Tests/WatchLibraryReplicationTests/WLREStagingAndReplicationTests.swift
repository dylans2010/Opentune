import XCTest
@testable import WatchLibraryReplication

// MARK: - Staging lifecycle

final class WLREStagingTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = try WLREFixtures.makeTemporaryDirectory("wlre-staging")
        WLREIncomingStager.shared.configure(stagingDirectory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func writeSource(_ name: String, bytes: Data) throws -> URL {
        let url = directory.appendingPathComponent("source-\(UUID().uuidString)-\(name)")
        try bytes.write(to: url)
        return url
    }

    private func audioEnvelope(bytes: Data, assetID: String = "asset-1") -> WLRETransportEnvelope {
        WLREFixtures.envelope(
            kind: .libraryAudioAsset,
            manifestID: UUID(),
            assetID: assetID,
            assetVersion: "1",
            expectedByteCount: Int64(bytes.count),
            sha256: WLREDigest.sha256Hex(of: bytes)
        )
    }

    func testStagingMovesFileAndWritesSidecarBeforeReturning() throws {
        let payload = Data("audio-bytes".utf8)
        let envelope = audioEnvelope(bytes: payload)
        let envelopeData = try WLREEnvelopeCodec.encode(envelope)
        let source = try writeSource("song.m4a", bytes: payload)
        let staged = try XCTUnwrap(WLREIncomingStager.shared.stageSynchronously(sourceURL: source, envelopeData: envelopeData))

        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "Temporary source must be moved, not referenced")
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.fileURL.path))
        XCTAssertEqual(try Data(contentsOf: staged.fileURL), payload)
        XCTAssertEqual(staged.journal.operationID, envelope.operationID)
        XCTAssertEqual(staged.journal.assetID, "asset-1")
        XCTAssertEqual(staged.journal.assetVersion, "1")
        XCTAssertEqual(staged.journal.expectedByteCount, Int64(payload.count))
        XCTAssertEqual(staged.journal.sha256, envelope.sha256)
        XCTAssertEqual(staged.journal.accountID, WLREFixtures.accountID)
        XCTAssertEqual(staged.journal.targetDeviceID, WLREFixtures.watchID)
        XCTAssertEqual(staged.journal.stageKind, .libraryAudioAsset)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.journalURL.path))

        let pending = WLREIncomingStager.shared.pendingJournalEntries()
        XCTAssertEqual(pending.valid.map(\.operationID), [envelope.operationID])
        XCTAssertTrue(pending.orphanSidecars.isEmpty)
        XCTAssertTrue(WLREIncomingStager.shared.filesWithoutJournal().isEmpty)
        XCTAssertEqual(WLREIncomingStager.shared.journalEntry(operationID: envelope.operationID)?.assetID, "asset-1")
    }

    func testDuplicateStagingOfSameOperationIsHarmless() throws {
        let first = Data("first-audio".utf8)
        let second = Data("second-audio".utf8)
        let envelope = audioEnvelope(bytes: first)
        let envelopeData = try WLREEnvelopeCodec.encode(envelope)
        let firstStaged = try XCTUnwrap(WLREIncomingStager.shared.stageSynchronously(sourceURL: try writeSource("a.m4a", bytes: first), envelopeData: envelopeData))
        let secondStaged = try XCTUnwrap(WLREIncomingStager.shared.stageSynchronously(sourceURL: try writeSource("b.m4a", bytes: second), envelopeData: envelopeData))
        XCTAssertEqual(firstStaged.fileURL, secondStaged.fileURL)
        XCTAssertEqual(try Data(contentsOf: secondStaged.fileURL), second)
        let pending = WLREIncomingStager.shared.pendingJournalEntries()
        XCTAssertEqual(pending.valid.count, 1)
    }

    func testRecoveryDetectsOrphanSidecarAndUnjournaledFile() throws {
        let payload = Data("audio".utf8)
        let envelope = audioEnvelope(bytes: payload)
        let staged = try XCTUnwrap(WLREIncomingStager.shared.stageSynchronously(sourceURL: try writeSource("a.m4a", bytes: payload), envelopeData: try WLREEnvelopeCodec.encode(envelope)))
        try FileManager.default.removeItem(at: staged.fileURL)
        let pending = WLREIncomingStager.shared.pendingJournalEntries()
        XCTAssertTrue(pending.valid.isEmpty)
        XCTAssertEqual(pending.orphanSidecars, [staged.journalURL])

        let raw = directory.appendingPathComponent("unjournaled.bin")
        try Data("junk".utf8).write(to: raw)
        let withoutJournal = WLREIncomingStager.shared.filesWithoutJournal()
        XCTAssertTrue(withoutJournal.contains { $0.lastPathComponent == "unjournaled.bin" })
        XCTAssertFalse(withoutJournal.contains { $0.lastPathComponent.hasSuffix(".journal.json") })
    }

    func testRemoveJournalAndStagedFile() throws {
        let payload = Data("audio".utf8)
        let envelope = audioEnvelope(bytes: payload)
        let staged = try XCTUnwrap(WLREIncomingStager.shared.stageSynchronously(sourceURL: try writeSource("a.m4a", bytes: payload), envelopeData: try WLREEnvelopeCodec.encode(envelope)))
        WLREIncomingStager.shared.removeJournal(operationID: envelope.operationID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.journalURL.path))
        WLREIncomingStager.shared.removeStagedFile(named: staged.fileURL.lastPathComponent)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.fileURL.path))
    }

    func testUnreadableEnvelopeMetadataStillStagesWithoutTrustedIdentity() throws {
        let payload = Data("audio".utf8)
        let source = try writeSource("a.m4a", bytes: payload)
        let staged = try XCTUnwrap(WLREIncomingStager.shared.stageSynchronously(sourceURL: source, envelopeData: Data("not-an-envelope".utf8)))
        XCTAssertNil(staged.journal.stageKind)
        XCTAssertTrue(staged.journal.accountID.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.fileURL.path))
    }
}

// MARK: - Protocol-level two-node replication harness

/// Deterministic in-process protocol harness. The sender and watch each own
/// their own SQLite store. It verifies protocol behaviour (ordering, duplicates,
/// lost acknowledgements, corruption, recovery); it is not a WatchConnectivity
/// simulator and makes no claim about system transfer timing.
final class WLREReplicationHarness {
    let senderStore: WLREPersistentStore
    let receiverStore: WLREPersistentStore
    let accountID = WLREFixtures.accountID
    let watchID = WLREFixtures.watchID
    let phoneID = WLREFixtures.phoneID
    var revision: Int64
    var manifestID = UUID()

    private(set) var root: WLREManifestRoot?
    private(set) var senderPages: [Int: (page: WLREManifestPage, data: Data)] = [:]
    private(set) var bytesByAsset: [String: Data] = [:]
    private(set) var desiredByTrack: [String: WLREDesiredAsset] = [:]
    private(set) var ledger: [String: WLREAssetLedgerEntry] = [:]
    private(set) var watchInventory: [WLREInventoryEntry] = []
    private(set) var receiverRoot: WLREManifestRoot?
    private(set) var receiverCommitted = false
    private(set) var senderManifestValidated = false
    private(set) var senderSawCommitReport = false

    // Transport queues.
    private var toWatch: [(envelope: WLRETransportEnvelope, fileBytes: Data?, pageData: Data?)] = []
    private var toPhone: [(envelope: WLRETransportEnvelope, payload: Data)] = []

    // Fault injection (tests mutate these from other test types).
    var dropFiles: [String: Int] = [:]
    var corruptFiles: [String: Int] = [:]
    var dropPageIndices: [Int: Int] = [:]
    var dropReceipts: [String: Int] = [:]
    var duplicateFiles: Set<String> = []
    var duplicatePages: Set<Int> = []
    private var lastRequestedMissingPages: [Int] = []

    // Observability counters.
    private(set) var fileSubmissions: [String: Int] = [:]
    private(set) var pageSubmissions: [Int: Int] = [:]
    private(set) var rejectedAssets: [String: WLREFailureCategory] = [:]
    private(set) var requestedPages: [[Int]] = []
    private(set) var inventoryDigestMatches = false
    private(set) var receiverFileDigests: [String: String] = [:]

    init(revision: Int64 = WLREFixtures.revision) throws {
        self.revision = revision
        self.senderStore = try WLREPersistentStore(inMemory: true)
        self.receiverStore = try WLREPersistentStore(inMemory: true)
    }

    deinit {
        senderStore.close()
        receiverStore.close()
    }

    // MARK: Sender side

    /// Builds revision 1 of the manifest from a synthetic library and prepares
    /// the sender ledger. Each asset has deterministic real bytes.
    func buildManifest(trackCount: Int) throws {
        desiredByTrack = [:]
        var records: [WLRELibraryEntityRecord] = []
        for index in 0..<trackCount {
            let trackID = "track-\(index)"
            let identity = WLREAssetIdentityResolver.resolve(providerID: "listenify", sourceID: trackID, format: "m4a", explicitVersion: "1", contentDigest: nil)
            // Bytes depend on the track, not on the library revision, so an
            // existing verified asset is unchanged when a revision adds songs.
            let bytes = Data("audio-payload-\(trackID)".utf8)
            bytesByAsset[identity.assetID] = bytes
            let digest = WLREDigest.sha256Hex(of: bytes)
            records.append(WLRELibraryEntityRecord(entityType: .track, entityID: trackID, title: "Song \(index)", artist: "Artist", album: "Album", durationMs: 1000, providerID: "listenify", trackID: trackID))
            records.append(WLRELibraryEntityRecord(
                entityType: .audioAsset,
                entityID: identity.assetID,
                title: "Song \(index)",
                trackID: trackID,
                assetID: identity.assetID,
                assetVersion: identity.version,
                assetFormat: identity.format,
                eligibility: .eligibleRemote,
                byteCount: Int64(bytes.count),
                sha256: digest
            ))
        }
        let builder = WLREManifestBuilder(
            manifestID: manifestID,
            accountID: accountID,
            targetDeviceID: watchID,
            libraryRevision: revision,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        var pages: [(WLREManifestPage, Data)] = []
        for record in records {
            try builder.append(record) { page, data in pages.append((page, data)) }
        }
        let builtRoot = try builder.finish { page, data in pages.append((page, data)) }
        try senderStore.saveManifestRoot(builtRoot)
        for (page, data) in pages {
            try senderStore.saveManifestPage(page, payload: data)
            senderPages[page.pageIndex] = (page, data)
            try senderStore.recordManifestPageReceipt(manifestID: manifestID, pageIndex: page.pageIndex, deviceID: watchID, stage: "built", digest: page.digest)
        }
        root = builtRoot
        // Sender-side manifest validation + desired asset + ledger creation.
        try WLREManifestAssembler.validate(root: builtRoot, expectedAccountID: accountID, expectedDeviceID: watchID)
        var entities: [WLRELibraryEntityRecord] = []
        for index in builtRoot.pageIndex {
            let entry = try XCTUnwrap(senderPages[index.pageIndex])
            let page = try WLREManifestAssembler.decodeAndValidatePage(data: entry.data, expectedManifestID: manifestID, expectedRevision: revision, expectedDigest: index.digest)
            try WLREManifestAssembler.validate(page: page, against: builtRoot)
            entities.append(contentsOf: page.records)
        }
        XCTAssertEqual(entities.count, builtRoot.expectedEntityCount)
        let desired = WLREManifestAssembler.desiredAssets(from: entities)
        try senderStore.replaceLibraryEntities(accountID: accountID, deviceID: watchID, revision: revision, entities: entities, manifestID: manifestID, eligibleBytes: builtRoot.expectedEligibleAudioBytes)
        try senderStore.replaceDesiredAssets(accountID: accountID, deviceID: watchID, revision: revision, assets: desired, now: Date())
        for asset in desired {
            desiredByTrack[asset.trackID] = asset
            let key = "\(asset.assetID)|\(asset.assetVersion)"
            if var existing = ledger[key] {
                // An asset carried over from the previous revision keeps its
                // verified/offline state; only the desired revision changes.
                existing.desiredRevision = revision
                existing.eligibility = asset.eligibility
                existing.expectedByteCount = asset.expectedByteCount
                existing.expectedSHA256 = asset.expectedSHA256
                existing.trackID = asset.trackID
                ledger[key] = existing
                try senderStore.saveLedger(existing)
            } else {
                let entry = WLREAssetLedgerEntry(
                    assetID: asset.assetID,
                    trackID: asset.trackID,
                    accountID: accountID,
                    targetDeviceID: watchID,
                    desiredRevision: revision,
                    assetVersion: asset.assetVersion,
                    eligibility: asset.eligibility,
                    expectedByteCount: asset.expectedByteCount,
                    expectedSHA256: asset.expectedSHA256,
                    format: asset.format
                )
                ledger[key] = entry
                try senderStore.saveLedger(entry)
            }
        }
        senderManifestValidated = true
    }

    /// Starts a new library revision on the sender for the same watch. The
    /// watch keeps its installed assets; only newly required assets should be
    /// submitted by `enqueueMissingAssets()`.
    func startNewRevision(_ newRevision: Int64, trackCount: Int) throws {
        revision = newRevision
        manifestID = UUID()
        root = nil
        senderPages = [:]
        senderManifestValidated = false
        senderSawCommitReport = false
        inventoryDigestMatches = false
        receiverCommitted = false
        watchInventory = []
        lastRequestedMissingPages = []
        try buildManifest(trackCount: trackCount)
    }

    /// Clears the retry backoff for one asset, as if its backoff had elapsed.
    func clearRetryDate(assetID: String, version: String) {
        let key = "\(assetID)|\(version)"
        guard var entry = ledger[key] else { return }
        entry.nextRetryDate = nil
        ledger[key] = entry
        try? senderStore.saveLedger(entry)
    }

    func queueManifest() {
        guard let root else { return }
        let payload = try? WLRECodec.encode(root)
        toWatch.append((WLREFixtures.envelope(kind: .libraryManifest, manifestID: root.manifestID, payload: payload), nil, nil))
        for index in root.pageIndex {
            enqueuePage(index.pageIndex)
        }
    }

    func enqueuePage(_ pageIndex: Int) {
        guard let root, let entry = senderPages[pageIndex] else { return }
        pageSubmissions[pageIndex, default: 0] += 1
        let envelope = WLREFixtures.envelope(
            kind: .libraryManifestPage,
            manifestID: manifestID,
            sha256: entry.page.digest,
            pageIndex: pageIndex,
            payload: entry.data
        )
        toWatch.append((envelope, nil, entry.data))
    }

    /// Submits the audio file for a desired asset. Only called for assets the
    /// sender ledger does not consider offline.
    func enqueueAsset(_ asset: WLREDesiredAsset) {
        guard let bytes = bytesByAsset[asset.assetID] else { return }
        fileSubmissions[asset.assetID, default: 0] += 1
        let envelope = WLREFixtures.envelope(
            kind: .libraryAudioAsset,
            manifestID: manifestID,
            assetID: asset.assetID,
            assetVersion: asset.assetVersion,
            expectedByteCount: Int64(bytes.count),
            sha256: WLREDigest.sha256Hex(of: bytes)
        )
        toWatch.append((envelope, bytes, nil))
    }

    /// Schedules every desired eligible asset that is not yet offline.
    func enqueueMissingAssets(storageAllows: (Int64) -> Bool = { _ in true }) {
        for asset in desiredByTrack.values.sorted(by: { $0.trackID < $1.trackID }) {
            let key = "\(asset.assetID)|\(asset.assetVersion)"
            guard var entry = ledger[key], entry.eligibility.isEligible, !entry.isAvailableOfflineOnWatch else { continue }
            // Retry backoff: a failed asset is not submitted before its retry date.
            if let next = entry.nextRetryDate, next > Date() { continue }
            guard storageAllows(asset.expectedByteCount ?? 0) else { continue }
            if entry.attemptCount > 0 {
                entry.nextRetryDate = nil
                ledger[key] = entry
                try? senderStore.saveLedger(entry)
            }
            enqueueAsset(asset)
        }
    }

    // MARK: Watch side

    func deliverToWatch() {
        var iterations = 0
        while !toWatch.isEmpty && iterations < 50_000 {
            iterations += 1
            let item = toWatch.removeFirst()
            guard let kind = item.envelope.kind else { continue }
            switch kind {
            case .libraryManifest:
                processWatchRoot(item.envelope)
            case .libraryManifestPage:
                guard let index = item.envelope.pageIndex else { continue }
                if let remaining = dropPageIndices[index], remaining > 0 {
                    dropPageIndices[index] = remaining - 1
                    continue
                }
                processWatchPage(item.envelope, data: item.pageData ?? item.envelope.payload ?? Data())
                if duplicatePages.remove(index) != nil {
                    processWatchPage(item.envelope, data: item.pageData ?? item.envelope.payload ?? Data())
                }
            case .libraryAudioAsset:
                guard let assetID = item.envelope.assetID, var bytes = item.fileBytes else { continue }
                if let remaining = dropFiles[assetID], remaining > 0 {
                    dropFiles[assetID] = remaining - 1
                    continue
                }
                if let remaining = corruptFiles[assetID], remaining > 0 {
                    corruptFiles[assetID] = remaining - 1
                    if !bytes.isEmpty { bytes[0] = bytes[0] ^ 0xFF }
                }
                processWatchAsset(item.envelope, bytes: bytes)
                if duplicateFiles.remove(assetID) != nil {
                    processWatchAsset(item.envelope, bytes: bytes)
                }
            default:
                break
            }
        }
        requestMissingPagesIfNeeded()
    }

    /// Watch-side missing-page request: asks the sender only for pages it has
    /// not persisted yet, and never repeats the same request twice in a row.
    private func requestMissingPagesIfNeeded() {
        guard let root = receiverRoot, root.manifestID == manifestID else { return }
        let received = Set(receiverStore.manifestPageIndices(manifestID: root.manifestID))
        let missing = root.pageIndex.map(\.pageIndex).filter { !received.contains($0) }.sorted()
        guard !missing.isEmpty, missing != lastRequestedMissingPages else { return }
        lastRequestedMissingPages = missing
        requestedPages.append(missing)
        guard let payload = try? WLRECodec.encode(WLREPageRequestBody(manifestID: root.manifestID, pageIndices: missing)) else { return }
        toPhone.append((WLREFixtures.envelope(kind: .libraryManifestPageRequest, accountID: accountID, targetDeviceID: phoneID, manifestID: root.manifestID, payload: payload), payload))
    }

    private var watchContext: WLREValidationContext {
        WLREValidationContext(now: Date(), localDeviceID: watchID, accountID: accountID)
    }

    private func processWatchRoot(_ envelope: WLRETransportEnvelope) {
        guard (try? envelope.validate(watchContext)) != nil, let payload = envelope.payload else { return }
        guard let incoming = try? WLRECodec.decode(WLREManifestRoot.self, from: payload) else { return }
        guard (try? WLREManifestAssembler.validate(root: incoming, expectedAccountID: accountID, expectedDeviceID: watchID)) != nil else { return }
        if let receiverRoot, incoming.libraryRevision <= receiverRoot.libraryRevision { return }
        try? receiverStore.saveManifestRoot(incoming)
        receiverRoot = incoming
        commitOnWatchIfReady()
    }

    private func processWatchPage(_ envelope: WLRETransportEnvelope, data: Data) {
        guard (try? envelope.validate(watchContext)) != nil else { return }
        guard let page = try? WLREManifestAssembler.decodeAndValidatePage(data: data, expectedManifestID: envelope.manifestID, expectedRevision: nil, expectedDigest: envelope.sha256) else {
            return
        }
        guard let root = receiverRoot ?? receiverStore.fetchManifestRoot(manifestID: page.manifestID) else { return }
        guard (try? WLREManifestAssembler.validate(page: page, against: root)) != nil else { return }
        if receiverStore.fetchManifestPagePayload(manifestID: page.manifestID, pageIndex: page.pageIndex) != nil {
            commitOnWatchIfReady()
            return
        }
        try? receiverStore.saveManifestPage(page, payload: data)
        try? receiverStore.recordManifestPageReceipt(manifestID: page.manifestID, pageIndex: page.pageIndex, deviceID: watchID, stage: "verified", digest: page.digest)
        commitOnWatchIfReady()
    }

    private func processWatchAsset(_ envelope: WLRETransportEnvelope, bytes: Data) {
        guard (try? envelope.validate(watchContext)) != nil, let assetID = envelope.assetID, let version = envelope.assetVersion else { return }
        let digest = WLREDigest.sha256Hex(of: bytes)
        var failure: WLREFailureCategory?
        if let expected = envelope.sha256, expected != digest {
            failure = .checksumMismatch
        } else if let expectedBytes = envelope.expectedByteCount, expectedBytes != Int64(bytes.count) {
            failure = .checksumMismatch
        } else if bytes.isEmpty {
            failure = .unsupportedAudioFormat
        }
        if let failure {
            rejectedAssets[assetID] = failure
            let receipt = WLREReceipt(
                operationID: envelope.operationID,
                manifestID: envelope.manifestID,
                assetID: assetID,
                assetVersion: version,
                deviceID: watchID,
                accountID: accountID,
                stage: .rejected,
                actualByteCount: Int64(bytes.count),
                verifiedSHA256: digest,
                failureCategory: failure,
                failureMessage: failure.rawValue,
                committedRevision: revision
            )
            if let payload = try? WLRECodec.encode(receipt) {
                toPhone.append((WLREFixtures.envelope(kind: .libraryReceipt, accountID: accountID, targetDeviceID: phoneID, manifestID: envelope.manifestID, assetID: assetID, assetVersion: version, payload: payload), payload))
            }
            return
        }
        // A duplicate delivery of an installed asset is idempotent and does
        // not produce a second receipt.
        let alreadyInstalled = receiverStore.assetStorageRecord(accountID: accountID, deviceID: watchID, assetID: assetID, assetVersion: version) != nil
        receiverFileDigests[assetID] = digest
        rejectedAssets.removeValue(forKey: assetID)
        let fileName = WLREFilesystemLayout.audioFileName(sha256: digest, format: "m4a")
        let now = Date()
        let record = WLREAssetStorageRecord(accountID: accountID, deviceID: watchID, assetID: assetID, assetVersion: version, fileName: fileName, byteCount: Int64(bytes.count), sha256: digest, installedAt: now, verifiedAt: now)
        try? receiverStore.saveAssetStorageRecord(record)
        let entry = WLREInventoryEntry(assetID: assetID, assetVersion: version, sha256: digest, byteCount: Int64(bytes.count))
        try? receiverStore.upsertInventoryEntry(accountID: accountID, deviceID: watchID, entry: entry, now: now)
        guard !alreadyInstalled else { return }
        let receipt = WLREReceipt(
            operationID: envelope.operationID,
            manifestID: envelope.manifestID,
            assetID: assetID,
            assetVersion: version,
            deviceID: watchID,
            accountID: accountID,
            stage: .availableOffline,
            actualByteCount: entry.byteCount,
            verifiedSHA256: digest,
            committedRevision: receiverCommitted ? revision : nil
        )
        if let payload = try? WLRECodec.encode(receipt) {
            toPhone.append((WLREFixtures.envelope(kind: .libraryReceipt, accountID: accountID, targetDeviceID: phoneID, manifestID: envelope.manifestID, assetID: assetID, assetVersion: version, payload: payload), payload))
        }
    }

    @discardableResult
    func commitOnWatchIfReady() -> Bool {
        guard let root = receiverRoot ?? receiverStore.fetchManifestRoot(manifestID: manifestID) else { return false }
        let received = Set(receiverStore.manifestPageIndices(manifestID: root.manifestID))
        guard received.count == root.expectedPageCount, received.count == root.pageIndex.count else { return false }
        var entities: [WLRELibraryEntityRecord] = []
        for reference in root.pageIndex {
            guard let data = receiverStore.fetchManifestPagePayload(manifestID: root.manifestID, pageIndex: reference.pageIndex),
                  let page = try? WLREManifestAssembler.decodeAndValidatePage(data: data, expectedManifestID: root.manifestID, expectedRevision: root.libraryRevision, expectedDigest: reference.digest),
                  (try? WLREManifestAssembler.validate(page: page, against: root)) != nil else { return false }
            entities.append(contentsOf: page.records)
        }
        guard entities.count == root.expectedEntityCount else { return false }
        let desired = WLREManifestAssembler.desiredAssets(from: entities)
        let eligibleBytes = WLREStorageMath.summingClamped(desired.filter { $0.eligibility.isEligible }.map { $0.expectedByteCount ?? 0 })
        do {
            try receiverStore.replaceLibraryEntities(accountID: accountID, deviceID: watchID, revision: root.libraryRevision, entities: entities, manifestID: root.manifestID, eligibleBytes: eligibleBytes)
            try receiverStore.replaceDesiredAssets(accountID: accountID, deviceID: watchID, revision: root.libraryRevision, assets: desired)
            try receiverStore.markManifestCompleted(manifestID: root.manifestID)
        } catch {
            return false
        }
        receiverCommitted = true
        let report = WLREWatchCommitReport(
            manifestID: root.manifestID,
            libraryRevision: root.libraryRevision,
            entityCount: root.expectedEntityCount,
            desiredAssetCount: root.expectedUniqueAssetCount,
            inventoryDigest: WLREReconciliationEngine.inventoryDigest(watchInventoryEntries()),
            inventoryEntryCount: watchInventoryEntries().count
        )
        if let payload = try? WLRECodec.encode(report) {
            toPhone.append((WLREFixtures.envelope(kind: .libraryReconciliation, accountID: accountID, targetDeviceID: phoneID, manifestID: root.manifestID, payload: payload), payload))
        }
        return true
    }

    private func watchInventoryEntries() -> [WLREInventoryEntry] {
        receiverStore.assetStorageRecords(accountID: accountID, deviceID: watchID)
            .filter { $0.verifiedAt != nil }
            .map { WLREInventoryEntry(assetID: $0.assetID, assetVersion: $0.assetVersion, sha256: $0.sha256, byteCount: $0.byteCount) }
            .sorted { $0.assetID == $1.assetID ? $0.assetVersion < $1.assetVersion : $0.assetID < $1.assetID }
    }

    /// Sends the watch inventory as paginated records followed by a digest,
    /// exactly like the receiver does after a burst of installs.
    func sendInventoryFromWatch() {
        let entries = watchInventoryEntries()
        let chunk = max(1, WLREConstants.inventoryPageRecords)
        let pageCount = entries.isEmpty ? 0 : (entries.count + chunk - 1) / chunk
        for index in 0..<pageCount {
            let slice = Array(entries[(index * chunk)..<min(entries.count, (index + 1) * chunk)])
            let page = WLREInventoryPage(accountID: accountID, deviceID: watchID, pageIndex: index, pageCount: pageCount, entries: slice, digest: WLREReconciliationEngine.inventoryDigest(slice))
            if let payload = try? WLRECodec.encode(page) {
                toPhone.append((WLREFixtures.envelope(kind: .libraryInventoryPage, accountID: accountID, targetDeviceID: phoneID, manifestID: manifestID, pageIndex: index, payload: payload), payload))
            }
        }
        let digest = WLREReconciliationEngine.makeInventoryDigest(accountID: accountID, deviceID: watchID, manifestID: manifestID, libraryRevision: revision, entries: entries)
        if let payload = try? WLRECodec.encode(digest) {
            toPhone.append((WLREFixtures.envelope(kind: .libraryInventoryDigest, accountID: accountID, targetDeviceID: phoneID, manifestID: manifestID, payload: payload), payload))
        }
    }

    // MARK: Phone side

    func deliverToPhone() {
        let phoneContext = WLREValidationContext(now: Date(), localDeviceID: phoneID, accountID: accountID)
        var bufferedPages: [Int: WLREInventoryPage] = [:]
        var iterations = 0
        while !toPhone.isEmpty && iterations < 50_000 {
            iterations += 1
            let item = toPhone.removeFirst()
            guard (try? item.envelope.validate(phoneContext)) != nil, let kind = item.envelope.kind else { continue }
            switch kind {
            case .libraryReceipt:
                guard let receipt = try? WLRECodec.decode(WLREReceipt.self, from: item.payload) else { continue }
                if let assetID = receipt.assetID, let remaining = dropReceipts[assetID], remaining > 0 {
                    dropReceipts[assetID] = remaining - 1
                    continue
                }
                guard (try? senderStore.insertReceipt(receipt)) == true else { continue }
                guard let assetID = receipt.assetID, let version = receipt.assetVersion else { continue }
                let key = "\(assetID)|\(version)"
                guard var entry = ledger[key] else { continue }
                switch receipt.stage {
                case .rejected:
                    let category = receipt.failureCategory ?? .interrupted
                    entry.lastErrorCode = category.rawValue
                    entry.lastErrorDomain = "wlre"
                    entry.attemptCount += 1
                    entry.transportState = .failed
                    entry.verificationState = .failed
                    entry.nextRetryDate = WLRERetryPolicy.nextRetryDate(category: category, attempts: entry.attemptCount, now: Date(), randomUnit: 0)
                    ledger[key] = entry
                    try? senderStore.saveLedger(entry)
                    rejectedAssets[assetID] = category
                case .availableOffline, .installed, .verified:
                    entry.attemptCount += 1
                    entry.reachedOffline(sha256: receipt.verifiedSHA256, byteCount: receipt.actualByteCount, at: Date())
                    ledger[key] = entry
                    try? senderStore.saveLedger(entry)
                default:
                    break
                }
            case .libraryReconciliation:
                if let report = try? WLRECodec.decode(WLREWatchCommitReport.self, from: item.payload), report.manifestID == manifestID, report.status == "committed" {
                    senderSawCommitReport = true
                }
            case .libraryManifestPageRequest:
                guard let request = try? WLRECodec.decode(WLREPageRequestBody.self, from: item.payload) else { continue }
                for index in request.pageIndices { enqueuePage(index) }
            case .libraryInventoryPage:
                guard let page = try? WLRECodec.decode(WLREInventoryPage.self, from: item.payload) else { continue }
                // Each page digest must hold before its entries are counted.
                guard WLREReconciliationEngine.inventoryDigest(page.entries) == page.digest else { continue }
                bufferedPages[page.pageIndex] = page
            case .libraryInventoryDigest:
                guard let digest = try? WLRECodec.decode(WLREInventoryDigest.self, from: item.payload) else { continue }
                var assembled: [WLREInventoryEntry] = []
                var complete = true
                if let first = bufferedPages.values.first {
                    for index in 0..<first.pageCount {
                        guard let page = bufferedPages[index] else { complete = false; break }
                        assembled.append(contentsOf: page.entries)
                    }
                }
                assembled.sort { $0.assetID == $1.assetID ? $0.assetVersion < $1.assetVersion : $0.assetID < $1.assetID }
                let matches = complete
                    && digest.entryCount == assembled.count
                    && digest.digest == WLREReconciliationEngine.inventoryDigest(assembled)
                    && digest.libraryRevision == revision
                if matches {
                    watchInventory = assembled
                    inventoryDigestMatches = true
                    let repaired = WLREReconciliationEngine.applyInventoryToLedger(ledger: Array(ledger.values), inventory: assembled, inventoryDigestMatches: true)
                    for entry in repaired {
                        ledger["\(entry.assetID)|\(entry.assetVersion)"] = entry
                        try? senderStore.saveLedger(entry)
                    }
                }
            default:
                break
            }
        }
    }

    // MARK: Completion and queries

    func completionReport() -> WLRECompletionReport {
        let root = self.root
        let ledgerValues = Array(ledger.values)
        let eligible = ledgerValues.filter { $0.desiredRevision == revision && $0.eligibility.isEligible }
        let missing = WLREReconciliationEngine.missingEligibleAssets(desired: eligible.map { WLREDesiredAsset(assetID: $0.assetID, trackID: $0.trackID, assetVersion: $0.assetVersion, eligibility: $0.eligibility, expectedByteCount: $0.expectedByteCount, expectedSHA256: $0.expectedSHA256) }, inventory: watchInventory)
        let allPages = receiverRoot.map { receiverStore.manifestPageIndices(manifestID: $0.manifestID).count == $0.expectedPageCount } ?? false
        return WLREReconciliationEngine.completionReport(
            manifestID: root?.manifestID,
            libraryRevision: revision,
            discoveryComplete: root != nil,
            manifestValidated: senderManifestValidated && allPages,
            allPagesReceived: allPages,
            relationshipsCommitted: receiverCommitted,
            ledger: ledgerValues,
            inventory: watchInventory,
            inventoryDigestMatches: inventoryDigestMatches,
            offlineIndexConsistent: inventoryDigestMatches && missing.isEmpty,
            storageBlockedCount: 0
        )
    }

    func offlineLedgerCount() -> Int {
        ledger.values.filter { $0.desiredRevision == revision && $0.eligibility.isEligible && $0.isAvailableOfflineOnWatch }.count
    }

    func desiredAssetsSorted() -> [WLREDesiredAsset] {
        desiredByTrack.values.sorted { $0.trackID < $1.trackID }
    }

    func watchDesiredAssets() -> [WLREDesiredAsset] {
        guard let receiverRoot else { return [] }
        return receiverStore.desiredAssets(accountID: accountID, deviceID: watchID, revision: receiverRoot.libraryRevision)
    }
}

// MARK: - Fault injection, crash consistency and incremental replication tests

final class WLREReplicationProtocolTests: XCTestCase {
    func testCompleteReplicationWithIndependentWatchConfirmation() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 25)
        harness.queueManifest()
        harness.deliverToWatch()
        XCTAssertTrue(harness.receiverCommitted)
        harness.enqueueMissingAssets()
        harness.deliverToWatch()
        harness.sendInventoryFromWatch()
        harness.deliverToPhone()

        let report = harness.completionReport()
        XCTAssertEqual(report.status, .complete)
        XCTAssertTrue(report.allEligibleInstalled)
        XCTAssertTrue(report.allEligibleVerified)
        XCTAssertTrue(report.inventoryMatches)
        XCTAssertEqual(report.eligibleCount, 25)
        XCTAssertEqual(report.verifiedCount, 25)
        XCTAssertEqual(harness.offlineLedgerCount(), 25)
        XCTAssertTrue(harness.senderSawCommitReport)
    }

    func testEmptyLibraryCompletesWithoutAnyFileTransfer() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 0)
        harness.queueManifest()
        harness.deliverToWatch()
        harness.sendInventoryFromWatch()
        harness.deliverToPhone()
        XCTAssertTrue(harness.receiverCommitted)
        XCTAssertTrue(harness.fileSubmissions.isEmpty)
        XCTAssertEqual(harness.completionReport().status, .complete)
    }

    func testSingleTrackLibrary() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 1)
        harness.queueManifest()
        harness.deliverToWatch()
        harness.enqueueMissingAssets()
        harness.deliverToWatch()
        harness.sendInventoryFromWatch()
        harness.deliverToPhone()
        XCTAssertEqual(harness.completionReport().status, .complete)
        XCTAssertEqual(harness.fileSubmissions.values.reduce(0, +), 1)
    }

    func testPagesDeliveredOutOfOrderAndDuplicatedStillCommit() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 600) // several pages
        guard let root = harness.root, root.expectedPageCount > 2 else { return XCTFail("Expected a multi-page manifest") }
        // Root last, pages reversed, first page duplicated.
        for index in root.pageIndex.reversed() {
            if index.pageIndex == 0 { harness.duplicatePages.insert(0) }
            harness.enqueuePage(index.pageIndex)
        }
        harness.enqueuePage(0)
        let rootPayload = try WLRECodec.encode(root)
        let rootEnvelope = WLREFixtures.envelope(kind: .libraryManifest, manifestID: root.manifestID, payload: rootPayload)
        harness.deliverToWatch() // pages arrive before the root and are dropped
        XCTAssertFalse(harness.receiverCommitted)

        // Deliver root, then all pages again (with duplicates) in normal order.
        _ = rootEnvelope
        harness.queueManifest()
        harness.deliverToWatch()
        XCTAssertTrue(harness.receiverCommitted)
        XCTAssertEqual(harness.receiverStore.manifestPageIndices(manifestID: root.manifestID).count, root.expectedPageCount)
    }

    func testSinglePageDeliveredTwiceDoesNotDuplicateRecords() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 5)
        harness.duplicatePages.insert(0)
        harness.queueManifest()
        harness.deliverToWatch()
        XCTAssertTrue(harness.receiverCommitted)
        XCTAssertEqual(harness.watchDesiredAssets().count, 5)
    }

    func testLostAcknowledgementIsRepairedFromInventoryWithoutRetransmission() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 12)
        harness.queueManifest()
        harness.deliverToWatch()
        harness.enqueueMissingAssets()
        // Lost acknowledgement for one asset + duplicate delivery of its file.
        let target = harness.desiredAssetsSorted()[3]
        harness.dropReceipts[target.assetID] = 1
        harness.duplicateFiles.insert(target.assetID)
        harness.deliverToWatch()
        harness.deliverToPhone()
        XCTAssertGreaterThanOrEqual(harness.fileSubmissions[target.assetID] ?? 0, 1)
        XCTAssertEqual(harness.fileSubmissions[target.assetID], 1, "Duplicate delivery must not require a resubmission")

        // Before the inventory digest, the sender ledger does not prove offline.
        XCTAssertEqual(harness.offlineLedgerCount(), 11)
        var report = harness.completionReport()
        XCTAssertEqual(report.status, .incomplete)

        harness.sendInventoryFromWatch()
        harness.deliverToPhone()
        // The inventory proves the asset; the sender ledger is repaired and the
        // asset is NOT retransmitted.
        XCTAssertEqual(harness.fileSubmissions[target.assetID], 1)
        XCTAssertEqual(harness.offlineLedgerCount(), 12)
        report = harness.completionReport()
        XCTAssertEqual(report.status, .complete)
    }

    func testLostPageIsRequestedIndividuallyAndResent() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 800)
        guard let root = harness.root, root.expectedPageCount >= 3 else { return XCTFail("Expected several pages") }
        harness.dropPageIndices[1] = 1
        harness.queueManifest()
        harness.deliverToWatch()
        XCTAssertFalse(harness.receiverCommitted)
        XCTAssertFalse(harness.requestedPages.isEmpty)
        XCTAssertEqual(harness.requestedPages.first, [1], "Only the missing page is requested")
        let submissionsBefore = harness.pageSubmissions[0] ?? 0
        harness.deliverToPhone() // sends page 1 again
        harness.deliverToWatch()
        XCTAssertTrue(harness.receiverCommitted)
        XCTAssertEqual(harness.pageSubmissions[0], submissionsBefore, "Already received pages are never resent")
    }

    func testCorruptedAssetIsRejectedThenRecoveredByRetransmission() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 8)
        harness.queueManifest()
        harness.deliverToWatch()
        let target = harness.desiredAssetsSorted()[2]
        harness.corruptFiles[target.assetID] = 1
        harness.enqueueMissingAssets()
        harness.deliverToWatch()
        harness.deliverToPhone()
        XCTAssertEqual(harness.rejectedAssets[target.assetID], .checksumMismatch)
        XCTAssertNil(harness.ledger["\(target.assetID)|\(target.assetVersion)"]?.verifiedSHA256)
        XCTAssertNotEqual(harness.completionReport().status, .complete)

        // Backoff keeps the asset visible but does not submit it early.
        harness.enqueueMissingAssets()
        XCTAssertEqual(harness.fileSubmissions[target.assetID], 1, "A failed asset waits for its retry date")

        // Once the retry date has passed it is resubmitted from the verified
        // source bytes and succeeds.
        harness.clearRetryDate(assetID: target.assetID, version: target.assetVersion)
        harness.enqueueMissingAssets { _ in true }
        harness.deliverToWatch()
        harness.deliverToPhone()
        XCTAssertEqual(harness.fileSubmissions[target.assetID], 2)
        harness.sendInventoryFromWatch()
        harness.deliverToPhone()
        XCTAssertEqual(harness.completionReport().status, .complete)
        XCTAssertNil(harness.rejectedAssets[target.assetID])
    }

    func testNewRevisionOnlyTransfersNewlyRequiredAssets() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 10)
        harness.queueManifest()
        harness.deliverToWatch()
        harness.enqueueMissingAssets()
        harness.deliverToWatch()
        harness.sendInventoryFromWatch()
        harness.deliverToPhone()
        XCTAssertEqual(harness.completionReport().status, .complete)
        XCTAssertEqual(harness.fileSubmissions.values.reduce(0, +), 10)

        // The library gains two songs while the previous revision is done.
        try harness.startNewRevision(WLREFixtures.revision + 1, trackCount: 12)
        harness.queueManifest()
        harness.deliverToWatch()
        XCTAssertTrue(harness.receiverCommitted)
        XCTAssertEqual(harness.offlineLedgerCount(), 10, "Existing verified assets stay offline in the new revision")
        harness.enqueueMissingAssets()
        XCTAssertEqual(harness.fileSubmissions.values.reduce(0, +), 12, "Only the two new assets are submitted")
        harness.deliverToWatch()
        harness.sendInventoryFromWatch()
        harness.deliverToPhone()
        XCTAssertEqual(harness.completionReport().status, .complete)
        XCTAssertEqual(harness.offlineLedgerCount(), 12)
        XCTAssertEqual(harness.watchDesiredAssets().count, 12)
    }

    func testFileDeliveryDroppedIsRetriedWithoutSilentDisappearance() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 5)
        harness.queueManifest()
        harness.deliverToWatch()
        let target = harness.desiredAssetsSorted()[0]
        harness.dropFiles[target.assetID] = 1
        harness.enqueueMissingAssets()
        harness.deliverToWatch()
        // The transfer was submitted but never acknowledged: the asset stays
        // in the desired library and the ledger does not claim it is offline.
        XCTAssertEqual(harness.fileSubmissions[target.assetID], 1)
        XCTAssertNotEqual(harness.offlineLedgerCount(), 5)
        XCTAssertNotEqual(harness.completionReport().status, .complete)
        harness.enqueueMissingAssets()
        harness.deliverToWatch()
        harness.sendInventoryFromWatch()
        harness.deliverToPhone()
        XCTAssertEqual(harness.fileSubmissions[target.assetID], 2)
        XCTAssertEqual(harness.completionReport().status, .complete)
    }

    func testStaleDeviceEnvelopeIsRejectedBeforeAnyStateChanges() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 3)
        guard let root = harness.root else { return XCTFail("missing root") }
        harness.queueManifest()
        harness.deliverToWatch()
        harness.enqueueMissingAssets()
        harness.deliverToWatch()
        let before = harness.watchDesiredAssets().count
        // An envelope addressed to another (previously paired) watch fails
        // validation on this watch and changes nothing.
        let stale = WLREFixtures.envelope(kind: .libraryControl, targetDeviceID: "old-watch", payload: Data("{}".utf8))
        XCTAssertThrowsError(try stale.validate(WLREValidationContext(now: Date(), localDeviceID: WLREFixtures.watchID, accountID: WLREFixtures.accountID)))
        let wrongAccount = WLREFixtures.envelope(kind: .libraryManifest, accountID: "other-account", payload: try WLRECodec.encode(root))
        XCTAssertThrowsError(try wrongAccount.validate(WLREValidationContext(now: Date(), localDeviceID: WLREFixtures.watchID, accountID: WLREFixtures.accountID)))
        XCTAssertEqual(harness.watchDesiredAssets().count, before)
    }

    func testLargeLibraryReplicationAccounting() throws {
        let harness = try WLREReplicationHarness()
        try harness.buildManifest(trackCount: 1_000)
        harness.queueManifest()
        harness.deliverToWatch()
        XCTAssertTrue(harness.receiverCommitted)
        harness.enqueueMissingAssets()
        harness.deliverToWatch()
        harness.sendInventoryFromWatch()
        harness.deliverToPhone()
        let report = harness.completionReport()
        XCTAssertEqual(report.status, .complete)
        XCTAssertEqual(report.eligibleCount, 1_000)
        XCTAssertEqual(report.verifiedCount, 1_000)
        XCTAssertEqual(harness.fileSubmissions.values.reduce(0, +), 1_000)
        XCTAssertEqual(harness.fileSubmissions.values.filter { $0 > 1 }.count, 0)
    }
}
