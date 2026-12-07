import XCTest
import Foundation
import AEFoundation
import AEPersistence

// MARK: - Helpers

private func tempDirectory(_ name: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("AEPersistenceTests-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func write(_ bytes: Int, to url: URL) throws {
    try Data(repeating: 0x5A, count: bytes).write(to: url)
}

private func files(in directory: URL) -> [URL] {
    (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
}

// MARK: - Content-addressed store

final class ContentAddressedStoreTests: XCTestCase {
    private var root: URL!
    private var store: ContentAddressedStore!

    override func setUpWithError() throws {
        root = try tempDirectory("blobs")
        store = try ContentAddressedStore(root: root)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
        store = nil
    }

    func testStoreReadDeleteRoundTrip() async throws {
        let payload = Data("audio experience".utf8)
        let digest = try await store.store(payload)
        XCTAssertEqual(digest.count, 64)
        XCTAssertEqual(digest, AESHA256.hexDigest(payload))
        let containsAfterStore = await store.contains(digest)
        XCTAssertTrue(containsAfterStore)
        let read = try await store.data(for: digest)
        XCTAssertEqual(read, payload)
        let byteCount = await store.byteCount(for: digest)
        XCTAssertEqual(byteCount, Int64(payload.count))

        try await store.remove(digest)
        let containsAfterRemove = await store.contains(digest)
        XCTAssertFalse(containsAfterRemove)
        do {
            _ = try await store.data(for: digest)
            XCTFail("A removed blob must not be readable.")
        } catch {
            XCTAssertEqual((error as? AEError)?.code, .notFound)
        }
    }

    func testStoreIsIdempotentAndLeavesNoStagingFiles() async throws {
        let payload = Data(repeating: 1, count: 4_096)
        let first = try await store.store(payload)
        let second = try await store.store(payload)
        XCTAssertEqual(first, second)
        let total = await store.totalBytes()
        XCTAssertEqual(total, Int64(payload.count))

        let leftovers = files(in: root).filter { $0.lastPathComponent.hasPrefix(ContentAddressedStore.temporaryPrefix) }
        XCTAssertTrue(leftovers.isEmpty, "Atomic writes must not leave staging files: \(leftovers)")
    }

    func testOrphanedStagingFilesAreRecovered() async throws {
        let orphan = root.appendingPathComponent(ContentAddressedStore.temporaryPrefix + UUID().uuidString)
        try Data(repeating: 9, count: 10).write(to: orphan)
        let removed = await store.removeOrphanedStagingFiles()
        XCTAssertEqual(removed, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
    }

    func testCorruptedBlobFailsVerificationAndIsQuarantined() async throws {
        let payload = Data(repeating: 7, count: 512)
        let digest = try await store.store(payload)
        let url = store.fileURL(for: digest)
        try Data(repeating: 8, count: 512).write(to: url)

        do {
            _ = try await store.data(for: digest)
            XCTFail("A corrupted blob must fail verification.")
        } catch {
            XCTAssertEqual((error as? AEError)?.code, .integrityFailure)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let quarantined = await store.quarantineContents()
        XCTAssertEqual(quarantined.count, 1)
    }

    func testMalformedDigestsAreRejected() async {
        do {
            _ = try await store.data(for: "not-a-digest")
            XCTFail("A malformed digest must be rejected.")
        } catch {
            XCTAssertEqual((error as? AEError)?.code, .invalidArgument)
        }
        let contains = await store.contains("../escape")
        XCTAssertFalse(contains)
    }

    func testStoreFromFileMatchesInMemoryDigest() async throws {
        let source = root.appendingPathComponent("source.bin")
        let payload = Data((0..<10_000).map { UInt8($0 % 251) })
        try payload.write(to: source)
        let digest = try await store.store(fileAt: source)
        XCTAssertEqual(digest, AESHA256.hexDigest(payload))
        let read = try await store.data(for: digest)
        XCTAssertEqual(read.count, payload.count)
    }
}

// MARK: - Catalog and queue

final class CatalogStoreTests: XCTestCase {
    private var directory: URL!
    private var catalog: AECatalogStore!

    override func setUpWithError() throws {
        directory = try tempDirectory("catalog")
        catalog = try AECatalogStore(directory: directory)
    }

    override func tearDown() async throws {
        if let catalog { await catalog.close() }
        if let directory { try? FileManager.default.removeItem(at: directory) }
        catalog = nil
        directory = nil
    }

    private var digestA: String { String(repeating: "a", count: 64) }
    private var digestB: String { String(repeating: "b", count: 64) }

    func testFreshDatabaseIsMigratedToTheLatestSchemaInWALMode() async throws {
        let schema = try await catalog.schemaVersion()
        XCTAssertEqual(schema, AECatalogStore.latestSchemaVersion)
        let journal = try await catalog.journalMode()
        XCTAssertEqual(journal.lowercased(), "wal")
        let integrity = try await catalog.integrityCheck()
        XCTAssertEqual(integrity, "ok")
    }

    func testTrackRoundTripAndRemoval() async throws {
        let record = AECatalogTrackRecord(
            contentSHA256: digestA,
            trackID: "track-1",
            analysisVersion: "test-1",
            analysisBlob: Data([1, 2, 3]),
            profileState: "optimized",
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        try await catalog.upsertTrack(record)
        let count = try await catalog.trackCount()
        XCTAssertEqual(count, 1)
        let loadedRecord = try await catalog.track(contentSHA256: digestA)
        let loaded = try XCTUnwrap(loadedRecord)
        XCTAssertEqual(loaded.trackID, "track-1")
        XCTAssertEqual(loaded.analysisBlob, Data([1, 2, 3]))
        XCTAssertEqual(loaded.profileState, "optimized")
        XCTAssertEqual(loaded.updatedAt.timeIntervalSince1970, 100, accuracy: 0.001)

        let profile = Data([9, 9, 9])
        try await catalog.setProfileState("optimized", profileBlob: profile, for: digestA)
        let updatedRecord = try await catalog.track(contentSHA256: digestA)
        let updated = try XCTUnwrap(updatedRecord)
        XCTAssertEqual(updated.profileBlob, profile)

        try await catalog.removeTrack(contentSHA256: digestA)
        let finalCount = try await catalog.trackCount()
        XCTAssertEqual(finalCount, 0)
        let missing = try await catalog.track(contentSHA256: digestA)
        XCTAssertNil(missing)
    }

    func testUpsertPreservesExistingAnalysisWhenOmitted() async throws {
        try await catalog.upsertTrack(
            AECatalogTrackRecord(contentSHA256: digestA, trackID: "track-1", analysisBlob: Data([1]))
        )
        try await catalog.upsertTrack(
            AECatalogTrackRecord(contentSHA256: digestA, trackID: "track-1", profileState: "outdated")
        )
        let omittedRecord = try await catalog.track(contentSHA256: digestA)
        let loaded = try XCTUnwrap(omittedRecord)
        XCTAssertEqual(loaded.analysisBlob, Data([1]))
        XCTAssertEqual(loaded.profileState, "outdated")
    }

    func testTracksNeedingAnalysisExcludesAnalysedRecords() async throws {
        try await catalog.upsertTrack(
            AECatalogTrackRecord(contentSHA256: digestA, trackID: "a", updatedAt: Date(timeIntervalSince1970: 1))
        )
        try await catalog.upsertTrack(
            AECatalogTrackRecord(
                contentSHA256: digestB,
                trackID: "b",
                analysisBlob: Data([1]),
                updatedAt: Date(timeIntervalSince1970: 2)
            )
        )
        let pending = try await catalog.tracksNeedingAnalysis()
        XCTAssertEqual(pending.map(\.contentSHA256), [digestA])
    }

    func testSetProfileStateForUnknownDigestThrows() async {
        do {
            try await catalog.setProfileState("optimized", profileBlob: nil, for: digestA)
            XCTFail("An unknown digest must throw.")
        } catch {
            XCTAssertEqual((error as? AEError)?.code, .notFound)
        }
    }

    func testQueueDedupeClaimAndBackoff() async throws {
        let first = try await catalog.enqueue(kind: "optimize", priority: 5, payload: Data([1]), dedupeKey: "track-a")
        let duplicate = try await catalog.enqueue(kind: "optimize", priority: 1, payload: Data([2]), dedupeKey: "track-a")
        XCTAssertEqual(first, duplicate)
        let queueCount = try await catalog.queueCount()
        XCTAssertEqual(queueCount, 1)

        let second = try await catalog.enqueue(kind: "analyze", priority: 1, payload: Data([3]), dedupeKey: "track-b")
        XCTAssertNotEqual(first, second)

        let firstClaimed = try await catalog.claimNext()
        let claimed = try XCTUnwrap(firstClaimed)
        XCTAssertEqual(claimed.id, second, "Lower priority numbers run first.")
        XCTAssertEqual(claimed.state, .claimed)
        let claimedCount = try await catalog.queueCount(state: .claimed)
        XCTAssertEqual(claimedCount, 1)

        try await catalog.complete(id: claimed.id)
        let completedCount = try await catalog.queueCount(state: .completed)
        XCTAssertEqual(completedCount, 1)

        let nextClaimed = try await catalog.claimNext()
        let pending = try XCTUnwrap(nextClaimed)
        XCTAssertEqual(pending.id, first)
        let afterFirstFailure = try await catalog.fail(
            id: first,
            error: "decode failed",
            maxAttempts: 2,
            baseDelaySeconds: 10
        )
        XCTAssertEqual(afterFirstFailure, .pending)
        let retriedItem = try await catalog.queueItem(id: first)
        let retried = try XCTUnwrap(retriedItem)
        XCTAssertEqual(retried.attempts, 1)
        XCTAssertEqual(retried.lastError, "decode failed")
        XCTAssertGreaterThan(retried.nextAttemptAt, Date())

        let afterSecondFailure = try await catalog.fail(id: first, error: "again", maxAttempts: 2)
        XCTAssertEqual(afterSecondFailure, .failed)
    }

    func testClaimedJobsAreRecovered() async throws {
        let id = try await catalog.enqueue(kind: "optimize", priority: 1, payload: Data())
        _ = try await catalog.claimNext()
        let claimedCount = try await catalog.queueCount(state: .claimed)
        XCTAssertEqual(claimedCount, 1)
        let recovered = try await catalog.recoverClaims()
        XCTAssertEqual(recovered, 1)
        let item = try await catalog.queueItem(id: id)
        XCTAssertEqual(item?.state, .pending)
    }

    func testOperationsAfterCloseThrow() async throws {
        await catalog.close()
        do {
            _ = try await catalog.trackCount()
            XCTFail("A closed catalog must refuse work.")
        } catch {
            XCTAssertEqual((error as? AEError)?.code, .invalidState)
        }
        catalog = nil
    }
}

// MARK: - Eviction

final class EvictionTests: XCTestCase {
    private var root: URL!
    private var manager: AEEvictableCacheQuotaManager!

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        root = nil
        manager = nil
    }

    private func prepare() throws {
        root = try tempDirectory("eviction")
        let cache = root.appendingPathComponent("RangeCache", isDirectory: true)
        let analysis = root.appendingPathComponent("Analysis", isDirectory: true)
        let containers = root.appendingPathComponent("Containers", isDirectory: true)
        for directory in [cache, analysis, containers] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try write(1_000, to: cache.appendingPathComponent("range.bin"))
        try write(1_000, to: analysis.appendingPathComponent("analysis.bin"))
        try write(1_000, to: containers.appendingPathComponent("master.ae"))
        manager = AEEvictableCacheQuotaManager(
            quotaBytes: 1_500,
            protectedGuard: AEProtectedAssetGuard(protectedRoots: [containers]),
            freeSpaceFloorBytes: 0
        )
    }

    func testLowestPriorityLeastRecentlyUsedIsEvictedFirst() async throws {
        try prepare()
        await manager.register(url: root.appendingPathComponent("RangeCache/range.bin"), bytes: 1_000, priority: 4, lastAccess: Date(timeIntervalSince1970: 1))
        await manager.register(url: root.appendingPathComponent("Analysis/analysis.bin"), bytes: 1_000, priority: 1, lastAccess: Date(timeIntervalSince1970: 2))
        await manager.register(url: root.appendingPathComponent("Containers/master.ae"), bytes: 1_000, priority: 1, lastAccess: Date(timeIntervalSince1970: 0))
        await manager.setQuota(2_500)

        let removed = try await manager.evictIfNeeded()
        XCTAssertEqual(removed.count, 1)
        XCTAssertEqual(removed.first?.path, "range.bin")
        XCTAssertEqual(removed.first?.reason, "quota")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("RangeCache/range.bin").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Analysis/analysis.bin").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Containers/master.ae").path))
        let audit = await manager.auditLog
        XCTAssertEqual(audit.count, 1)
    }

    func testProtectedRootsAreNeverEvictedEvenUnderPressure() async throws {
        try prepare()
        let containers = root.appendingPathComponent("Containers", isDirectory: true)
        await manager.register(contentsOf: containers, priority: 4)
        await manager.setQuota(0)
        let removed = try await manager.evictIfNeeded()
        XCTAssertTrue(removed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: containers.appendingPathComponent("master.ae").path))
    }

    func testFreeSpaceFloorStopsWhenOnlyProtectedAssetsRemain() async throws {
        try prepare()
        let containers = root.appendingPathComponent("Containers", isDirectory: true)
        manager = AEEvictableCacheQuotaManager(
            quotaBytes: 10_000,
            protectedGuard: AEProtectedAssetGuard(protectedRoots: [containers]),
            freeSpaceFloorBytes: .max
        )
        await manager.register(contentsOf: containers, priority: 1)
        let removed = try await manager.evictIfNeeded()
        XCTAssertTrue(removed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: containers.appendingPathComponent("master.ae").path))
    }

    func testGuardIsPathBoundaryAware() throws {
        root = try tempDirectory("guard")
        let protected = root.appendingPathComponent("Containers", isDirectory: true)
        let similar = root.appendingPathComponent("Containers2", isDirectory: true)
        try FileManager.default.createDirectory(at: protected, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: similar, withIntermediateDirectories: true)
        let guardValue = AEProtectedAssetGuard(protectedRoots: [protected])
        XCTAssertTrue(guardValue.isProtected(protected))
        XCTAssertTrue(guardValue.isProtected(protected.appendingPathComponent("a.ae")))
        XCTAssertFalse(guardValue.isProtected(similar.appendingPathComponent("a.ae")))
        XCTAssertThrowsError(try guardValue.assertDeletable(protected.appendingPathComponent("a.ae"))) { error in
            XCTAssertEqual((error as? AEError)?.code, .invalidState)
        }
    }
}

// MARK: - Persistence facade

final class PersistenceStoreTests: XCTestCase {
    private var root: URL!
    private var store: AEPersistenceStore!

    override func setUpWithError() throws {
        root = try tempDirectory("store")
        store = try AEPersistenceStore(root: root, quotaBytes: 100_000, freeSpaceFloorBytes: 0)
    }

    override func tearDown() async throws {
        if let store { await store.close() }
        if let root { try? FileManager.default.removeItem(at: root) }
        store = nil
        root = nil
    }

    func testDirectoryHierarchyIsCreated() {
        let directories = AEPersistenceDirectories(root: root)
        for directory in directories.all {
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path), directory.lastPathComponent)
        }
        XCTAssertTrue(directories.protectedRoots.contains(directories.containers))
        XCTAssertTrue(directories.protectedRoots.contains(directories.mixPresets))
    }

    func testStorageReportMeasuresRealFiles() async throws {
        let blobStore = try ContentAddressedStore(root: root.appendingPathComponent("Analysis"))
        let digest = try await blobStore.store(Data(repeating: 1, count: 800))
        let profile = root.appendingPathComponent("OptimizationProfiles/track.json")
        try write(400, to: profile)
        let container = root.appendingPathComponent("Containers/master.ae")
        try write(600, to: container)

        let report = await store.storageReport()
        XCTAssertGreaterThanOrEqual(report.analysisBytes, 800)
        XCTAssertGreaterThanOrEqual(report.profileBytes, 400)
        XCTAssertGreaterThanOrEqual(report.containerBytes, 600)
        XCTAssertEqual(report.protectedBytes, report.containerBytes)
        XCTAssertEqual(report.totalBytes, report.protectedBytes + report.evictableBytes)
        let stillStored = await blobStore.contains(digest)
        XCTAssertTrue(stillStored)
    }

    func testClearDisposableCacheLeavesProtectedAssetsAlone() async throws {
        let blobStore = try ContentAddressedStore(root: root.appendingPathComponent("Analysis"))
        let digest = try await blobStore.store(Data(repeating: 2, count: 64))
        let container = root.appendingPathComponent("Containers/master.ae")
        try write(32, to: container)

        let removed = try await store.clearDisposableAnalysisCache()
        XCTAssertEqual(removed, 1)
        let stillStored = await blobStore.contains(digest)
        XCTAssertFalse(stillStored)
        XCTAssertTrue(FileManager.default.fileExists(atPath: container.path))
    }

    func testQuotaEvictionLeavesOriginalsIntact() async throws {
        try write(4_000, to: root.appendingPathComponent("RangeCache/range.bin"))
        try write(4_000, to: root.appendingPathComponent("Containers/master.ae"))
        await store.eviction.setQuota(1_000)
        let removed = try await store.evictIfNeeded()
        XCTAssertTrue(removed.contains { $0.path == "range.bin" })
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Containers/master.ae").path))
    }

    func testDeviceSyncManifestReflectsCatalog() async throws {
        let digest = String(repeating: "c", count: 64)
        try await store.catalog.upsertTrack(
            AECatalogTrackRecord(contentSHA256: digest, trackID: "track-1", profileState: "optimized")
        )
        let manifest = try await store.deviceSyncManifest()
        XCTAssertEqual(manifest.entries.count, 1)
        XCTAssertEqual(manifest.entries.first?.trackID, "track-1")
    }
}
