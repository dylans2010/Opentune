import XCTest
@testable import OpenTunesCloudKit

final class IntelligenceSnapshotTests: XCTestCase {
    private let account = try! OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())

    func testSealAndOpenPreservePayloadAndChecksum() throws {
        let payload = Data(String(repeating: "{\"weight\":0.42}", count: 50).utf8)
        let envelope = try IntelligenceSnapshotCodec.seal(
            payload: payload,
            accountID: account,
            system: .recommendationKit,
            schemaVersion: 1,
            algorithmVersion: "4",
            modelVersion: "2026-11",
            revision: 7,
            compatibility: ["ios"]
        )
        XCTAssertEqual(envelope.checksum, CloudDigest.sha256Hex(payload))
        XCTAssertEqual(try IntelligenceSnapshotCodec.open(envelope), payload)
    }

    func testCorruptedPayloadFailsIntegrityCheck() throws {
        var envelope = try IntelligenceSnapshotCodec.seal(
            payload: Data("payload".utf8),
            accountID: account,
            system: .musicMemory,
            schemaVersion: 1,
            algorithmVersion: "1",
            modelVersion: "1",
            revision: 1,
            compatibility: ["ios"]
        )
        envelope.payload = try CloudCompression.compress(Data("tampered".utf8))
        XCTAssertThrowsError(try IntelligenceSnapshotCodec.open(envelope))
    }

    func testLargeSnapshotsMoveToObjectStorage() throws {
        // Incompressible bytes, so the sealed artifact genuinely exceeds the
        // inline Firestore budget.
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8]()
        bytes.reserveCapacity(900_000)
        for _ in 0..<900_000 { bytes.append(UInt8.random(in: 0...255, using: &generator)) }
        let payload = Data(bytes)
        let envelope = try IntelligenceSnapshotCodec.seal(
            payload: payload,
            accountID: account,
            system: .recommendationKit,
            schemaVersion: 1,
            algorithmVersion: "1",
            modelVersion: "1",
            revision: 2,
            compatibility: ["ios"]
        )
        let plan = IntelligenceSnapshotPolicy.plan(envelope: envelope)
        switch plan.storage {
        case .object(let object):
            XCTAssertTrue(object.path.contains(account.rawValue))
            XCTAssertEqual(object.checksum, envelope.checksum)
            XCTAssertEqual(object.byteCount, envelope.payload.count)
        case .inline:
            XCTFail("A 900 KB payload must not be inlined into Firestore.")
        }
    }

    func testStoreRejectsStaleSnapshot() async throws {
        let paths = CloudPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let store = IntelligenceSnapshotStore(accountID: account, paths: paths)
        let newer = try IntelligenceSnapshotCodec.seal(
            payload: Data("new".utf8), accountID: account, system: .musicMemory,
            schemaVersion: 1, algorithmVersion: "1", modelVersion: "1", revision: 10, compatibility: ["ios"]
        )
        let older = try IntelligenceSnapshotCodec.seal(
            payload: Data("old".utf8), accountID: account, system: .musicMemory,
            schemaVersion: 1, algorithmVersion: "1", modelVersion: "1", revision: 9, compatibility: ["ios"]
        )
        let accepted = try await store.accept(newer)
        XCTAssertEqual(accepted, Data("new".utf8))
        let stale = try await store.accept(older)
        XCTAssertNil(stale)
        let revision = await store.currentRevision(for: .musicMemory)
        XCTAssertEqual(revision, 10)
    }

    func testStoreRejectsAnotherAccountsSnapshot() async throws {
        let otherAccount = try OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())
        let paths = CloudPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let store = IntelligenceSnapshotStore(accountID: account, paths: paths)
        let envelope = try IntelligenceSnapshotCodec.seal(
            payload: Data("x".utf8), accountID: otherAccount, system: .musicMemory,
            schemaVersion: 1, algorithmVersion: "1", modelVersion: "1", revision: 1, compatibility: []
        )
        do {
            _ = try await store.accept(envelope)
            XCTFail("A snapshot for another account must never be accepted.")
        } catch let error as CloudError {
            XCTAssertEqual(error, .permissionDenied)
        }
    }
}

final class ListeningEventTests: XCTestCase {
    private let account = try! OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())
    private let device = DeviceID.generate()

    private func event(_ kind: ListeningEvent.Kind, song: String, id: String = UUID().uuidString.lowercased(), at offset: TimeInterval = 0) -> ListeningEvent {
        ListeningEvent(
            id: id,
            kind: kind,
            songID: song,
            artistID: "artist-\(song)",
            occurredAt: Date(timeIntervalSince1970: 1_700_000_000 + offset),
            deviceID: device
        )
    }

    func testAggregatesIgnoreDuplicateEventIdentifiers() {
        let duplicate = event(.songStarted, song: "a", id: "same-id")
        let aggregates = ListeningAggregates.aggregate([duplicate, duplicate, duplicate])
        XCTAssertEqual(aggregates.playCounts["a"], 1)
    }

    func testAggregatesAreOrderIndependent() {
        let events = [
            event(.songStarted, song: "a", at: 10),
            event(.songCompleted, song: "a", at: 20),
            event(.songSkipped, song: "b", at: 30),
            event(.songStarted, song: "b", at: 25),
        ]
        let forward = ListeningAggregates.aggregate(events)
        let reversed = ListeningAggregates.aggregate(events.reversed())
        XCTAssertEqual(forward, reversed)
        XCTAssertEqual(forward.completionCounts["a"], 1)
        XCTAssertEqual(forward.skipCounts["b"], 1)
        XCTAssertEqual(forward.playCounts.count, 2)
    }

    func testIngestorIsIdempotentAndDurable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ingestor = ListeningEventIngestor(accountID: account, paths: CloudPaths(root: root))
        let first = try await ingestor.record(event(.songStarted, song: "a", id: "fixed"))
        let second = try await ingestor.record(event(.songStarted, song: "a", id: "fixed"))
        XCTAssertTrue(first)
        XCTAssertFalse(second)
        let pending = await ingestor.pendingCount
        XCTAssertEqual(pending, 1)

        let reloaded = ListeningEventIngestor(accountID: account, paths: CloudPaths(root: root))
        let reloadedPending = await reloaded.pendingCount
        XCTAssertEqual(reloadedPending, 1)
        let again = try await reloaded.record(event(.songStarted, song: "a", id: "fixed"))
        XCTAssertFalse(again, "Deduplication survives a restart.")

        try await reloaded.markUploaded(["fixed"])
        let afterUpload = await reloaded.pendingCount
        XCTAssertEqual(afterUpload, 0)
    }

    func testOutOfOrderBatchStillCountsEachCompletionOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ingestor = ListeningEventIngestor(accountID: account, paths: CloudPaths(root: root))
        _ = try await ingestor.record([
            event(.songCompleted, song: "a", id: "e3", at: 30),
            event(.songStarted, song: "a", id: "e1", at: 10),
            event(.songCompleted, song: "a", id: "e2", at: 20),
        ])
        let aggregates = await ingestor.aggregates()
        XCTAssertEqual(aggregates.completionCounts["a"], 2)
        XCTAssertEqual(aggregates.playCounts["a"], 1)
    }
}

final class MusicMemoryTests: XCTestCase {
    private let account = try! OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())

    func testEmptyLocalProfileNeverErasesEstablishedCloudProfile() {
        var cloud = MusicMemoryProfile(accountID: account, revision: 5)
        cloud.artistAffinities["artist"] = LearnedAffinity(score: 0.8, observations: 40)

        let emptyLocal = MusicMemoryProfile(accountID: account)

        let merged = MusicMemoryProfile.merge(current: cloud, incoming: emptyLocal)
        XCTAssertEqual(merged.artistAffinities["artist"]?.observations, 40)
        XCTAssertEqual(merged.revision, 5)
    }

    func testAffinitiesMergeWeightedByObservations() {
        var a = MusicMemoryProfile(accountID: account)
        a.artistAffinities["x"] = LearnedAffinity(score: 1, observations: 1)
        var b = MusicMemoryProfile(accountID: account)
        b.artistAffinities["x"] = LearnedAffinity(score: -1, observations: 3)

        let merged = MusicMemoryProfile.merge(current: a, incoming: b)
        XCTAssertEqual(merged.artistAffinities["x"]?.observations, 4)
        XCTAssertEqual(merged.artistAffinities["x"]?.score ?? 0, -0.5, accuracy: 0.0001)
    }

    func testCountsTakeTheHigherEvidenceAndInstructionsFollowNewest() {
        var older = MusicMemoryProfile(accountID: account, updatedAt: Date(timeIntervalSince1970: 100))
        older.skipCounts["s"] = 3
        older.explicitInstructions = ["no metal"]
        var newer = MusicMemoryProfile(accountID: account, updatedAt: Date(timeIntervalSince1970: 200))
        newer.skipCounts["s"] = 5
        newer.explicitInstructions = ["no metal", "more jazz"]

        let merged = MusicMemoryProfile.merge(current: older, incoming: newer)
        XCTAssertEqual(merged.skipCounts["s"], 5)
        XCTAssertEqual(merged.explicitInstructions, ["no metal", "more jazz"])
    }

    func testRecommendationProfilePreservesProcessedEventIDs() {
        var a = RecommendationProfile(accountID: account)
        a.processedEventIDs = ["e1", "e2"]
        var b = RecommendationProfile(accountID: account)
        b.processedEventIDs = ["e2", "e3"]

        let merged = RecommendationProfile.merge(current: a, incoming: b)
        XCTAssertEqual(merged.processedEventIDs, ["e1", "e2", "e3"])
    }
}
