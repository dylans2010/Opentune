import XCTest
@testable import WatchSyncEngine

final class WatchSyncEngineTests: XCTestCase {
    // MARK: - Helpers

    private func sampleLibrary(revision: Int64 = 1) -> WSESongLibrarySnapshot {
        let songs = [
            WSESongRecord(id: "s1", title: "One", artist: "A", album: "First", durationMs: 180_000),
            WSESongRecord(id: "s2", title: "Two", artist: "B", album: "Second", durationMs: 200_000),
        ]
        return WSESongLibrarySnapshot(
            revision: revision,
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            songs: songs,
            playlists: [
                WSEPlaylistRecord(id: "p1", name: "Mix", descriptionText: "A mix", songIDs: ["s1", "s2"]),
                WSEPlaylistRecord(id: "p2", name: "Empty", songIDs: []),
            ],
            favoriteSongIDs: ["s1"],
            savedAlbums: ["First"],
            savedArtists: ["A"],
            recentlyPlayed: [WSEPlayHistoryRecord(id: "h1", songID: "s2", playedAt: Date(timeIntervalSince1970: 1_700_000_000))]
        )
    }

    private func policy(scope: String = "scope-1") -> WSESnapshotImportPolicy {
        WSESnapshotImportPolicy(
            expectedAccountScope: scope,
            expectedSourceDeviceID: "iphone",
            expectedDestinationDeviceID: "watch"
        )
    }

    // MARK: - Pairing

    func testPairingCodeValidationSingleUseAndExpiry() {
        var manager = WSEPairingCodeManager()
        let now = Date()
        let active = manager.generate(at: now, code: "123456")
        XCTAssertEqual(active.code, "123456")
        XCTAssertEqual(manager.validate("123456", at: now.addingTimeInterval(1)), .valid)
        manager.consume()
        XCTAssertEqual(manager.validate("123456", at: now.addingTimeInterval(2)), .alreadyUsed)
        manager.generate(at: now, code: "654321")
        XCTAssertEqual(manager.validate("000000", at: now.addingTimeInterval(1)), .invalidCode)
        XCTAssertEqual(manager.validate("654321", at: now.addingTimeInterval(200)), .valid)
        XCTAssertEqual(manager.validate("654321", at: now.addingTimeInterval(400)), .expired)
    }

    func testPairingCodeAttemptLimitBurnsCode() {
        var manager = WSEPairingCodeManager(lifetime: 120, maximumAttempts: 3)
        let now = Date()
        manager.generate(at: now, code: "111111")
        XCTAssertEqual(manager.validate("000000", at: now), .invalidCode)
        XCTAssertEqual(manager.validate("000000", at: now), .invalidCode)
        XCTAssertEqual(manager.validate("000000", at: now), .tooManyAttempts)
        XCTAssertEqual(manager.validate("111111", at: now), .tooManyAttempts)
    }

    func testGeneratedCodeIsSixDigits() {
        for _ in 0..<50 {
            let code = WSESecurity.confirmationCode()
            XCTAssertEqual(code.count, 6)
            XCTAssertTrue(code.allSatisfy(\.isNumber))
        }
    }

    func testPairingConfirmConsumesCodeAndValidatesAccount() {
        var manager = WSEPairingCodeManager()
        let now = Date()
        manager.generate(at: now, code: "222222")
        var session = WSEPairingSession(initiatorDeviceID: "iphone", accountScope: "scope-1", createdAt: now, expiresAt: now.addingTimeInterval(120))
        let wrongAccount = WSEPairingConfirmation(sessionID: session.sessionID, code: "222222", deviceID: "watch", accepted: true)
        XCTAssertThrowsError(try WSEPairingDecision.confirm(session: &session, codeManager: &manager, confirmation: wrongAccount, expectedAccountScope: "other", at: now))
        let confirmation = WSEPairingConfirmation(sessionID: session.sessionID, code: "222222", deviceID: "watch", accepted: true)
        XCTAssertNoThrow(try WSEPairingDecision.confirm(session: &session, codeManager: &manager, confirmation: confirmation, expectedAccountScope: "scope-1", at: now))
        XCTAssertEqual(session.state, .approved)
        XCTAssertEqual(manager.validate("222222", at: now), .alreadyUsed)
    }

    func testMigrationPreservesValidRecordAndRejectsUnproven() {
        let legacy = WSEPairingMigration.LegacyWatchRecord(installationID: "w1", accountScope: "scope", deviceName: "Dylan's Watch", manifestRevision: 4)
        let migrated = WSEPairingMigration.migrate(legacy: legacy, secretAvailable: true)
        XCTAssertEqual(migrated?.credential.peerDeviceID, "w1")
        XCTAssertEqual(migrated?.baseRevision, 4)
        XCTAssertEqual(migrated?.needsReplacementSnapshot, true)
        XCTAssertNil(WSEPairingMigration.migrate(legacy: legacy, secretAvailable: false))
        let empty = WSEPairingMigration.LegacyWatchRecord(installationID: "", accountScope: "")
        XCTAssertNil(WSEPairingMigration.migrate(legacy: empty, secretAvailable: true))
    }

    // MARK: - Compression

    func testCompressionRoundTripAllAlgorithms() throws {
        let data = Data(String(repeating: "Listenify library snapshot line\n", count: 5_000).utf8)
        for algorithm in WSECompressionAlgorithm.allCases {
            let compressed = try WSECompression.compressData(data, algorithm: algorithm)
            XCTAssertLessThan(compressed.count, data.count)
            let restored = try WSECompression.decompressData(compressed, algorithm: algorithm, maximumSize: data.count * 2)
            XCTAssertEqual(restored, data)
        }
        XCTAssertThrowsError(try WSECompression.decompressData(Data([0x00, 0x01, 0x02, 0x03]), algorithm: .lzfse, maximumSize: 1024))
    }

    func testCompressionFileRoundTripAndLimit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.json")
        let compressed = directory.appendingPathComponent("source.lzfse")
        let restored = directory.appendingPathComponent("restored.json")
        let data = Data(String(repeating: "{\"id\":\"song\"}\n", count: 20_000).utf8)
        try data.write(to: source)
        let sizes = try WSECompression.compressFile(at: source, to: compressed, algorithm: .lzfse)
        XCTAssertEqual(sizes.uncompressedSize, Int64(data.count))
        XCTAssertEqual(sizes.compressedSize, Int64((try Data(contentsOf: compressed)).count))
        let restoredBytes = try WSECompression.decompressFile(at: compressed, to: restored, algorithm: .lzfse, expectedUncompressedSize: Int64(data.count))
        XCTAssertEqual(restoredBytes, Int64(data.count))
        XCTAssertEqual(try Data(contentsOf: restored), data)
        XCTAssertThrowsError(try WSECompression.decompressFile(at: compressed, to: restored, algorithm: .lzfse, expectedUncompressedSize: 100))
    }

    // MARK: - Snapshot

    func testSnapshotBuildAndImportSingleAndSegmented() throws {
        let library = sampleLibrary()
        let bundle = try WSESnapshotBuilder.build(
            snapshot: library,
            accountScope: "scope-1",
            sourceDeviceID: "iphone",
            destinationDeviceID: "watch",
            segmentBytes: 64
        )
        XCTAssertGreaterThan(bundle.segments.count, 1)
        let manifest = bundle.manifest
        XCTAssertEqual(manifest.baseRevision, 1)
        XCTAssertEqual(manifest.recordCounts.songs, 2)
        XCTAssertEqual(manifest.recordCounts.playlists, 2)
        XCTAssertEqual(manifest.checksum.count, 64)
        XCTAssertEqual(manifest.compression, .lzfse)
        let decoded = try WSESnapshotImporter.assemble(segments: bundle.segments, policy: policy())
        XCTAssertEqual(decoded.songs.map(\.id), ["s1", "s2"])
        XCTAssertEqual(decoded.playlists.first(where: { $0.id == "p1" })?.songIDs, ["s1", "s2"])
        XCTAssertEqual(decoded.favoriteSongIDs, ["s1"])
        XCTAssertEqual(decoded.revision, 1)

        let single = try WSESnapshotBuilder.build(
            snapshot: library,
            accountScope: "scope-1",
            sourceDeviceID: "iphone",
            destinationDeviceID: "watch"
        )
        XCTAssertEqual(single.segments.count, 1)
        let singleDecoded = try WSESnapshotImporter.decode(compressedData: single.compressedData, manifest: single.manifest, policy: policy())
        XCTAssertEqual(singleDecoded.songs.count, 2)
        let payload = try WSECodec.encode(library.normalized())
        XCTAssertEqual(single.manifest.uncompressedSize, Int64(payload.count))
    }

    func testSnapshotRejectsCorruptionWrongAccountAndMissingSegment() throws {
        let bundle = try WSESnapshotBuilder.build(
            snapshot: sampleLibrary(),
            accountScope: "scope-1",
            sourceDeviceID: "iphone",
            destinationDeviceID: "watch",
            segmentBytes: 64
        )
        var corrupt = bundle.segments
        corrupt[1].data[0] ^= 0xFF
        XCTAssertThrowsError(try WSESnapshotImporter.assemble(segments: corrupt, policy: policy()))
        XCTAssertThrowsError(try WSESnapshotImporter.assemble(segments: Array(bundle.segments.dropLast()), policy: policy()))
        XCTAssertThrowsError(try WSESnapshotImporter.assemble(segments: bundle.segments, policy: policy(scope: "scope-2")))
        let single = try WSESnapshotBuilder.build(snapshot: sampleLibrary(), accountScope: "scope-1", sourceDeviceID: "iphone", destinationDeviceID: "watch")
        var data = single.compressedData
        data[0] ^= 0xFF
        XCTAssertThrowsError(try WSESnapshotImporter.decode(compressedData: data, manifest: single.manifest, policy: policy()))
        var wrongVersion = single.manifest
        wrongVersion.protocolVersion = 1
        XCTAssertThrowsError(try WSESnapshotImporter.decode(compressedData: single.compressedData, manifest: wrongVersion, policy: policy()))
    }

    func testSnapshotRejectsBrokenPlaylistRelationship() throws {
        var broken = sampleLibrary()
        broken.playlists[0].songIDs = ["missing"]
        let bundle = try WSESnapshotBuilder.build(
            snapshot: broken,
            accountScope: "scope-1",
            sourceDeviceID: "iphone",
            destinationDeviceID: "watch"
        )
        XCTAssertThrowsError(try WSESnapshotImporter.decode(compressedData: bundle.compressedData, manifest: bundle.manifest, policy: policy()))
    }

    // MARK: - Transaction

    func testTransactionCommitAndRollbackKeepPreviousFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("library.json")
        try Data("old".utf8).write(to: destination)
        let manager = WSETransactionManager(directory: directory)
        let staged = try manager.stage(data: Data("new".utf8), transactionID: "t1")
        try manager.commit(stagedURL: staged, to: destination)
        XCTAssertEqual(try Data(contentsOf: destination), Data("new".utf8))
        let missing = directory.appendingPathComponent("does-not-exist")
        XCTAssertThrowsError(try manager.commit(stagedURL: missing, to: destination))
        XCTAssertEqual(try Data(contentsOf: destination), Data("new".utf8))
    }

    // MARK: - Delta engine

    func testDiffAndApplyDeltaRoundTrip() throws {
        let base = sampleLibrary(revision: 1)
        var updated = base
        updated.revision = 5
        updated.songs.append(WSESongRecord(id: "s3", title: "Three", artist: "C"))
        updated.playlists[0].songIDs = ["s2", "s1", "s3"]
        updated.playlists[0].name = "Better Mix"
        updated.playlists.removeAll { $0.id == "p2" }
        updated.playlists.append(WSEPlaylistRecord(id: "p3", name: "New", songIDs: ["s3"]))
        updated.favoriteSongIDs = ["s2"]
        updated.savedAlbums = ["First", "Third"]
        updated.playbackPreferences.volume = 0.5
        updated.recentlyPlayed = [WSEPlayHistoryRecord(songID: "s3", playedAt: Date())]

        let changes = WSEDeltaEngine.diff(from: base, to: updated, sourceDeviceID: "iphone", accountScope: "scope-1", baseRevision: 1)
        XCTAssertTrue(changes.contains { $0.kind == .songAdded && $0.entityID == "s3" })
        XCTAssertTrue(changes.contains { $0.kind == .songAddedToPlaylist && $0.payload.songID == "s3" })
        XCTAssertTrue(changes.contains { $0.kind == .playlistRenamed && $0.entityID == "p1" })
        XCTAssertTrue(changes.contains { $0.kind == .playlistDeleted && $0.entityID == "p2" })
        XCTAssertTrue(changes.contains { $0.kind == .playlistCreated && $0.entityID == "p3" })
        XCTAssertTrue(changes.contains { $0.kind == .favoriteRemoved && $0.entityID == "s1" })
        XCTAssertTrue(changes.contains { $0.kind == .favoriteAdded && $0.entityID == "s2" })
        XCTAssertTrue(changes.contains { $0.kind == .preferenceChanged })

        var revisioned: [WSEChangeRecord] = []
        for (index, change) in changes.enumerated() {
            var copy = change
            copy.revision = Int64(index + 2)
            revisioned.append(copy)
        }
        let delta = WSELibraryDelta(baseRevision: 1, targetRevision: 5, changes: revisioned)
        let applied = try WSEDeltaEngine.apply(delta: delta, to: base)
        XCTAssertEqual(applied.revision, 5)
        XCTAssertEqual(applied.songs.count, 3)
        XCTAssertEqual(applied.playlists.first(where: { $0.id == "p1" })?.name, "Better Mix")
        XCTAssertEqual(Set(applied.playlists.first(where: { $0.id == "p1" })?.songIDs ?? []), Set(["s1", "s2", "s3"]))
        XCTAssertNil(applied.playlists.first(where: { $0.id == "p2" }))
        XCTAssertNotNil(applied.playlists.first(where: { $0.id == "p3" }))
        XCTAssertEqual(applied.favoriteSongIDs, ["s2"])
        XCTAssertEqual(applied.playbackPreferences.volume, 0.5)
        XCTAssertEqual(applied.savedAlbums, ["First", "Third"])
    }

    func testDeltaRejectsGapAndStaleRevision() throws {
        let base = sampleLibrary(revision: 4)
        let delta = WSELibraryDelta(baseRevision: 2, targetRevision: 6)
        XCTAssertThrowsError(try WSEDeltaEngine.apply(delta: delta, to: base)) { error in
            XCTAssertEqual(error as? WSEError, .journalGap(4))
        }
        let old = WSELibraryDelta(baseRevision: 1, targetRevision: 3)
        XCTAssertEqual(try WSEDeltaEngine.apply(delta: old, to: base).revision, 4)
        let snapshotRequired = WSELibraryDelta(baseRevision: 4, targetRevision: 5, requiresSnapshot: true)
        XCTAssertThrowsError(try WSEDeltaEngine.apply(delta: snapshotRequired, to: base))
    }

    func testMutationBatchAcceptsRejectsDuplicateAndTombstone() {
        let base = sampleLibrary(revision: 3)
        var context = WSEMutationContext(accountScope: "scope-1", authoritativeDeviceID: "iphone", nextRevision: 3)
        var applied = WSEAppliedMutations()
        var tombstones: [String: WSETombstone] = [:]

        let addTrack = WSEChangeRecord(
            mutationID: "m1",
            entityID: "p1",
            entityType: .playlist,
            kind: .songAddedToPlaylist,
            sourceDeviceID: "watch",
            accountScope: "scope-1",
            baseRevision: 3,
            logicalClock: 1,
            payload: WSEChangePayload(songID: "s3", playlistID: "p1")
        )
        let favourite = WSEChangeRecord(
            mutationID: "m2",
            entityID: "s2",
            entityType: .favorite,
            kind: .favoriteAdded,
            sourceDeviceID: "watch",
            accountScope: "scope-1",
            baseRevision: 3,
            logicalClock: 2,
            payload: WSEChangePayload(songID: "s2")
        )
        let missing = WSEChangeRecord(
            mutationID: "m3",
            entityID: "p1",
            entityType: .playlist,
            kind: .songAddedToPlaylist,
            sourceDeviceID: "watch",
            accountScope: "scope-1",
            baseRevision: 3,
            logicalClock: 3,
            payload: WSEChangePayload(songID: "nope", playlistID: "p1")
        )
        let wrongAccount = WSEChangeRecord(
            mutationID: "m4",
            entityID: "p1",
            entityType: .playlist,
            kind: .playlistRenamed,
            sourceDeviceID: "watch",
            accountScope: "other",
            baseRevision: 3,
            logicalClock: 4,
            payload: WSEChangePayload(name: "Bad")
        )

        // The song must exist for the add to pass.
        var withSong = base
        withSong.songs.append(WSESongRecord(id: "s3", title: "Three", artist: "C"))
        let outcome = WSEDeltaEngine.apply(
            mutations: WSEMutationBatch(baseRevision: 3, mutations: [addTrack, favourite, missing, wrongAccount]),
            to: withSong,
            context: &context,
            applied: &applied,
            tombstones: &tombstones
        )
        XCTAssertEqual(outcome.accepted.map(\.mutationID).sorted(), ["m1", "m2"])
        XCTAssertEqual(outcome.rejected.count, 2)
        XCTAssertTrue(outcome.snapshot.playlists.first(where: { $0.id == "p1" })?.songIDs.contains("s3") ?? false)
        XCTAssertTrue(outcome.snapshot.favoriteSongIDs.contains("s2"))
        XCTAssertEqual(outcome.context.nextRevision, 5)
        XCTAssertEqual(outcome.delta?.changes.count, 2)

        // Duplicate submission is acknowledged, not applied twice.
        let replay = WSEDeltaEngine.apply(
            mutations: WSEMutationBatch(baseRevision: 3, mutations: [favourite]),
            to: outcome.snapshot,
            context: &context,
            applied: &applied,
            tombstones: &tombstones
        )
        XCTAssertEqual(replay.snapshot, outcome.snapshot)
        XCTAssertEqual(replay.accepted.count, 1)
        XCTAssertNil(replay.delta)

        // Delete, then a late update to the deleted playlist must not revive it.
        let delete = WSEChangeRecord(
            mutationID: "m5",
            entityID: "p2",
            entityType: .playlist,
            kind: .playlistDeleted,
            sourceDeviceID: "iphone",
            accountScope: "scope-1",
            baseRevision: 5,
            logicalClock: 10
        )
        let deleted = WSEDeltaEngine.apply(
            mutations: WSEMutationBatch(baseRevision: 5, mutations: [delete]),
            to: replay.snapshot,
            context: &context,
            applied: &applied,
            tombstones: &tombstones
        )
        XCTAssertNil(deleted.snapshot.playlists.first(where: { $0.id == "p2" }))
        let lateRename = WSEChangeRecord(
            mutationID: "m6",
            entityID: "p2",
            entityType: .playlist,
            kind: .playlistRenamed,
            sourceDeviceID: "watch",
            accountScope: "scope-1",
            baseRevision: 5,
            logicalClock: 11,
            payload: WSEChangePayload(name: "Ghost")
        )
        let late = WSEDeltaEngine.apply(
            mutations: WSEMutationBatch(baseRevision: 5, mutations: [lateRename]),
            to: deleted.snapshot,
            context: &context,
            applied: &applied,
            tombstones: &tombstones
        )
        XCTAssertNil(late.snapshot.playlists.first(where: { $0.id == "p2" }))
        XCTAssertEqual(late.rejected.first?.mutationID, "m6")
    }

    func testMutationOrderIsDeterministicAcrossDevices() {
        func run(order: [WSEChangeRecord]) -> WSESongLibrarySnapshot {
            var context = WSEMutationContext(accountScope: "s", authoritativeDeviceID: "iphone", nextRevision: 1)
            var applied = WSEAppliedMutations()
            var tombstones: [String: WSETombstone] = [:]
            return WSEDeltaEngine.apply(
                mutations: WSEMutationBatch(baseRevision: 1, mutations: order),
                to: sampleLibrary(revision: 1),
                context: &context,
                applied: &applied,
                tombstones: &tombstones
            ).snapshot
        }
        let watch = WSEChangeRecord(mutationID: "b", entityID: "p1", entityType: .playlist, kind: .playlistRenamed, sourceDeviceID: "watch", accountScope: "s", baseRevision: 1, logicalClock: 5, payload: WSEChangePayload(name: "Watch"))
        let phone = WSEChangeRecord(mutationID: "a", entityID: "p1", entityType: .playlist, kind: .playlistRenamed, sourceDeviceID: "iphone", accountScope: "s", baseRevision: 1, logicalClock: 5, payload: WSEChangePayload(name: "Phone"))
        XCTAssertEqual(run(order: [watch, phone]), run(order: [phone, watch]))
        // Device id breaks the logical-clock tie, deterministically.
        XCTAssertEqual(run(order: [watch, phone]).playlists.first(where: { $0.id == "p1" })?.name, "Watch")
    }

    func testHistoryUpdatedMutationIsAcceptedAndEmitsDelta() {
        let base = sampleLibrary(revision: 3)
        var context = WSEMutationContext(accountScope: "scope-1", authoritativeDeviceID: "iphone", nextRevision: 3)
        var applied = WSEAppliedMutations()
        var tombstones: [String: WSETombstone] = [:]
        let playedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let record = WSEPlayHistoryRecord(songID: "s1", playedAt: playedAt)
        let mutation = WSEChangeRecord(
            mutationID: "h1",
            entityID: "s1",
            entityType: .history,
            kind: .historyUpdated,
            sourceDeviceID: "watch",
            accountScope: "scope-1",
            baseRevision: 3,
            logicalClock: 1,
            payload: WSEChangePayload(history: [record])
        )
        let outcome = WSEDeltaEngine.apply(
            mutations: WSEMutationBatch(baseRevision: 3, mutations: [mutation]),
            to: base,
            context: &context,
            applied: &applied,
            tombstones: &tombstones
        )
        XCTAssertEqual(outcome.accepted.map(\.mutationID), ["h1"])
        XCTAssertTrue(outcome.rejected.isEmpty)
        XCTAssertEqual(outcome.snapshot.recentlyPlayed, [record])
        XCTAssertEqual(outcome.delta?.changes.count, 1)
        XCTAssertEqual(outcome.delta?.changes.first?.kind, .historyUpdated)
    }

    // MARK: - Journal

    func testChangeJournalServesRangeAndDetectsGaps() {
        var journal = WSEChangeJournal(maximumRecords: 100, retentionRevisions: 5)
        journal.reset(revision: 10)
        var changes: [WSEChangeRecord] = []
        for revision in 11...20 {
            changes.append(WSEChangeRecord(entityID: "s\(revision)", entityType: .song, kind: .songUpdated, sourceDeviceID: "iphone", accountScope: "s", baseRevision: Int64(revision - 1), revision: Int64(revision)))
        }
        journal.append(contentsOf: changes)
        XCTAssertEqual(journal.latestRevision, 20)
        XCTAssertEqual(journal.changes(since: 20), [])
        XCTAssertEqual(journal.changes(since: 15)?.map(\.revision), [16, 17, 18, 19, 20])
        XCTAssertNil(journal.changes(since: 5))
        XCTAssertNil(journal.changes(since: 21))
        XCTAssertEqual(journal.oldestRevision, 16)
    }

    // MARK: - Envelope and state

    func testEnvelopeValidationReplayAndStateMachine() throws {
        let envelope = try WSEEnvelope(type: .deltaBatch, originDeviceID: "iphone", destinationDeviceID: "watch", accountScope: "scope", body: WSELibraryDelta(baseRevision: 1, targetRevision: 2))
        let context = WSEValidationContext(accountScope: "scope", knownDeviceIDs: ["iphone", "watch"], localDeviceID: "watch")
        XCTAssertNoThrow(try envelope.validate(context))
        XCTAssertThrowsError(try envelope.validate(WSEValidationContext(accountScope: "other", knownDeviceIDs: ["iphone"], localDeviceID: "watch")))
        XCTAssertThrowsError(try envelope.validate(WSEValidationContext(accountScope: "scope", knownDeviceIDs: ["other"], localDeviceID: "watch")))
        let pair = WSEEnvelope(type: .pairingResponse, originDeviceID: "watch")
        XCTAssertNoThrow(try pair.validate(WSEValidationContext(accountScope: "scope", knownDeviceIDs: ["iphone"], localDeviceID: "iphone")))
        var replay = WSEReplayGuard()
        XCTAssertTrue(replay.accept("id-1"))
        XCTAssertFalse(replay.accept("id-1"))

        var state = WSESyncState.unpaired
        XCTAssertEqual(WSESyncState.transition(from: state, event: .beginPairing), .awaitingPairing)
        state = .awaitingPairing
        XCTAssertEqual(WSESyncState.transition(from: state, event: .pairingApproved), .paired)
        state = .paired
        XCTAssertEqual(WSESyncState.transition(from: state, event: .bootstrapStarted), .preparingSnapshot)
        state = .preparingSnapshot
        XCTAssertEqual(WSESyncState.transition(from: state, event: .snapshotPrepared), .compressingSnapshot)
        state = .compressingSnapshot
        XCTAssertEqual(WSESyncState.transition(from: state, event: .snapshotCompressed), .queuedForTransfer)
        state = .queuedForTransfer
        XCTAssertEqual(WSESyncState.transition(from: state, event: .transferStarted), .transferringSnapshot)
        state = .transferringSnapshot
        XCTAssertEqual(WSESyncState.transition(from: state, event: .transferCompleted), .awaitingAcknowledgment)
        state = .awaitingAcknowledgment
        XCTAssertEqual(WSESyncState.transition(from: state, event: .receiptValidating), .validatingSnapshot)
        state = .validatingSnapshot
        XCTAssertEqual(WSESyncState.transition(from: state, event: .validationPassed), .importingSnapshot)
        state = .importingSnapshot
        XCTAssertEqual(WSESyncState.transition(from: state, event: .importCommitted), .applyingPendingChanges)
        state = .applyingPendingChanges
        XCTAssertEqual(WSESyncState.transition(from: state, event: .changesApplied), .synchronized)
        XCTAssertNil(WSESyncState.transition(from: .unpaired, event: .importCommitted))
        XCTAssertEqual(WSESyncState.transition(from: .paired, event: .connectionLost), .waitingForConnectivity)
        // A failed sync never unpairs, but an explicit revocation does.
        XCTAssertEqual(WSESyncState.transition(from: .transferringSnapshot, event: .failure), .failed)
        XCTAssertEqual(WSESyncState.transition(from: .failed, event: .retry), .paired)
        XCTAssertEqual(WSESyncState.transition(from: .failed, event: .pairingRevoked), .unpaired)
    }

    // MARK: - Transfer queue

    func testTransferQueueDeduplicatesRetriesAndRequiresReceipt() {
        var queue = WSETransferQueue()
        var snapshot = WSETransferTask(
            transactionID: "tx1",
            snapshotID: "snap1",
            kind: .snapshot,
            destinationDeviceID: "watch",
            baseRevision: 1,
            targetRevision: 1,
            ackState: .pending,
            sizeBytes: 1_000,
            checksum: "abc"
        )
        XCTAssertTrue(queue.enqueue(snapshot))
        snapshot.transferID = UUID().uuidString
        XCTAssertFalse(queue.enqueue(snapshot), "same snapshot work must not be queued twice")
        XCTAssertEqual(queue.readyTasks().count, 1)
        queue.markTransferring(transferID: queue.tasks[0].transferID)
        queue.updateProgress(transferID: queue.tasks[0].transferID, progress: 0.5)
        XCTAssertEqual(queue.progress().bytesTransferred, 500)
        let policy = WSERetryPolicy(baseDelay: 5, multiplier: 2, maximumDelay: 60, maximumAttempts: 3, jitterFraction: 0)
        let id = queue.tasks[0].transferID
        XCTAssertTrue(queue.markFailed(transferID: id, reason: "lost", policy: policy, at: Date(timeIntervalSince1970: 100), randomUnit: 0))
        XCTAssertEqual(queue.tasks[0].nextAttemptAt, Date(timeIntervalSince1970: 105))
        XCTAssertTrue(queue.readyTasks(at: Date(timeIntervalSince1970: 104)).isEmpty)
        XCTAssertEqual(queue.readyTasks(at: Date(timeIntervalSince1970: 105)).count, 1)
        XCTAssertTrue(queue.markFailed(transferID: id, reason: "lost", policy: policy, at: Date(timeIntervalSince1970: 200), randomUnit: 0))
        XCTAssertEqual(queue.tasks[0].nextAttemptAt, Date(timeIntervalSince1970: 210))
        XCTAssertFalse(queue.markFailed(transferID: id, reason: "lost", policy: policy, at: Date(timeIntervalSince1970: 300), randomUnit: 0))
        XCTAssertEqual(queue.tasks[0].state, .failed)
        queue.retry(transferID: id)
        XCTAssertEqual(queue.tasks[0].state, .pending)
        queue.markTransferring(transferID: id)
        queue.markAwaitingAcknowledgment(transferID: id)
        XCTAssertEqual(queue.awaitingAcknowledgmentCount, 1)
        XCTAssertEqual(queue.pendingCount, 1)
        queue.acknowledge(transferID: id, receipt: WSETransferReceipt(transferID: id, snapshotID: "snap1", kind: .snapshot, state: .complete, importedRevision: 1, importedSongCount: 2, importedPlaylistCount: 2))
        XCTAssertEqual(queue.tasks[0].state, .complete)
        XCTAssertEqual(queue.awaitingAcknowledgmentCount, 0)
        // Queue persists across launches.
        let data = try! JSONEncoder().encode(queue)
        let restored = try! JSONDecoder().decode(WSETransferQueue.self, from: data)
        XCTAssertEqual(restored, queue)
    }

    func testNegotiationAndHealthReportRedaction() throws {
        let local = WSECapabilities(protocolVersion: 2, schemaVersion: 3)
        let remote = WSECapabilities(protocolVersion: 2, schemaVersion: 1, supportsCompression: [.lzfse])
        let negotiated = try WSECapabilities.negotiate(local: local, remote: remote)
        XCTAssertEqual(negotiated.schemaVersion, 1)
        XCTAssertEqual(negotiated.supportsCompression, [.lzfse])
        XCTAssertThrowsError(try WSECapabilities.negotiate(local: WSECapabilities(protocolVersion: 1), remote: WSECapabilities(protocolVersion: 2)))
        let report = WSEHealthReport(recentEvents: [WSEEventLogRecord(category: "sync", name: "done", textValue: String(repeating: "x", count: 100))])
        XCTAssertEqual(report.redactedEventLog.first?.textValue, "redacted")
    }

    // MARK: - Storage capacity

    func testStorageDecisionDistinguishesUnknownFromEmpty() {
        let manager = WSEStorageCapacityManager.shared
        let unknown = WSEStorageMeasurement(availableBytes: nil, totalBytes: nil, isReliable: false, samples: [])
        // Unknown capacity must never look like "0 bytes free".
        XCTAssertEqual(manager.decide(requiredBytes: 1_000_000_000, measurement: unknown), .unknownCapacity)
        let empty = WSEStorageMeasurement(availableBytes: 0, totalBytes: 1000, isReliable: false, samples: [])
        XCTAssertEqual(manager.decide(requiredBytes: 1, measurement: empty), .unknownCapacity)

        let roomy = WSEStorageMeasurement(availableBytes: 1_000_000, totalBytes: 2_000_000, isReliable: true, samples: [])
        XCTAssertEqual(manager.decide(requiredBytes: 500_000, reserveBytes: 0, measurement: roomy), .sufficient)

        let tight = WSEStorageMeasurement(availableBytes: 100_000, totalBytes: 2_000_000, isReliable: true, samples: [])
        XCTAssertEqual(
            manager.decide(requiredBytes: 200_000, reserveBytes: 0, measurement: tight),
            .insufficient(needed: 200_000, available: 100_000)
        )
        // Reclaimable math with no reserve: 100k + 50k reclaim = 150k usable.
        XCTAssertEqual(
            manager.decide(requiredBytes: 200_000, reclaimableBytes: 50_000, reserveBytes: 0, measurement: tight),
            .insufficient(needed: 200_000, available: 100_000)
        )
        XCTAssertEqual(
            manager.decide(requiredBytes: 80_000, reclaimableBytes: 50_000, reserveBytes: 0, measurement: tight),
            .sufficient
        )
    }

    func testManifestStorageGuardHonorsReliability() throws {
        let library = sampleLibrary()
        let bundle = try WSESnapshotBuilder.build(
            snapshot: library,
            accountScope: "scope-1",
            sourceDeviceID: "iphone",
            destinationDeviceID: "watch"
        )
        var unreliable = policy()
        unreliable.availableBytes = 0
        unreliable.availableBytesReliable = false
        // Zero "available" with unreliable capacity must not reject the import.
        XCTAssertNoThrow(try WSESnapshotImporter.validateManifest(bundle.manifest, policy: unreliable))

        var reliable = policy()
        reliable.availableBytes = 0
        reliable.availableBytesReliable = true
        XCTAssertThrowsError(try WSESnapshotImporter.validateManifest(bundle.manifest, policy: reliable)) { error in
            guard case WSEError.insufficientStorage = error else {
                return XCTFail("expected insufficientStorage, got \(error)")
            }
        }
    }

    // MARK: - Inline snapshots

    func testInlineSnapshotPackUnpackRoundTrip() throws {
        let library = sampleLibrary()
        let bundle = try WSESnapshotBuilder.build(
            snapshot: library,
            accountScope: "scope-1",
            sourceDeviceID: "iphone",
            destinationDeviceID: "watch"
        )
        let blob = try WSEInlineSnapshot.pack(manifest: bundle.manifest, compressedData: bundle.compressedData)
        let (manifest, compressed) = try WSEInlineSnapshot.unpack(blob)
        XCTAssertEqual(manifest.snapshotID, bundle.manifest.snapshotID)
        XCTAssertEqual(manifest.checksum, bundle.manifest.checksum)
        XCTAssertEqual(compressed, bundle.compressedData)
        XCTAssertThrowsError(try WSEInlineSnapshot.unpack(Data([0x01, 0x02, 0x03])))
        // A corrupted magic or truncated blob is rejected structurally; the
        // compressed payload's checksum is verified later by the importer.
        var badMagic = blob
        badMagic[0] = 0x00
        XCTAssertThrowsError(try WSEInlineSnapshot.unpack(badMagic))
        XCTAssertThrowsError(try WSEInlineSnapshot.unpack(blob.prefix(4)))
    }

    func testBuildFromCompressedMatchesDirectBuild() throws {
        let library = sampleLibrary()
        let direct = try WSESnapshotBuilder.build(
            snapshot: library,
            accountScope: "scope-1",
            sourceDeviceID: "iphone",
            destinationDeviceID: "watch",
            segmentBytes: 64
        )
        let rebuilt = try WSESnapshotBuilder.buildFromCompressed(
            compressed: direct.compressedData,
            compression: direct.manifest.compression,
            uncompressedSize: direct.manifest.uncompressedSize,
            baseRevision: direct.manifest.baseRevision,
            recordCounts: direct.manifest.recordCounts,
            accountScope: "scope-1",
            sourceDeviceID: "iphone",
            destinationDeviceID: "watch",
            segmentBytes: 64
        )
        XCTAssertEqual(rebuilt.compressedData, direct.compressedData)
        XCTAssertEqual(rebuilt.manifest.checksum, direct.manifest.checksum)
        XCTAssertEqual(rebuilt.manifest.compressedSize, direct.manifest.compressedSize)
        XCTAssertEqual(rebuilt.manifest.uncompressedSize, direct.manifest.uncompressedSize)
        XCTAssertEqual(rebuilt.manifest.recordCounts, direct.manifest.recordCounts)
    }

    func testInlineSnapshotNegotiationRequiresBothPeers() throws {
        let both = WSECapabilities(supportsInlineSnapshots: true)
        let negotiated = try WSECapabilities.negotiate(local: both, remote: both)
        XCTAssertEqual(negotiated.supportsInlineSnapshots, true)

        let oneSided = try WSECapabilities.negotiate(
            local: both,
            remote: WSECapabilities(supportsInlineSnapshots: false)
        )
        XCTAssertEqual(oneSided.supportsInlineSnapshots, false)

        // Older builds persisted nil; nil must negotiate to false.
        let legacy = try WSECapabilities.negotiate(local: WSECapabilities(), remote: both)
        XCTAssertEqual(legacy.supportsInlineSnapshots, false)
    }

    // Regression: duplicate song and playlist ids in persisted or synced data
    // must never trap the dictionary lookups in the delta engine.
    func testDuplicateIdsNeverTrapDeltaDiff() {
        var library = sampleLibrary()
        library.songs.append(library.songs[0])
        library.playlists.append(library.playlists[0])
        let changes = WSEDeltaEngine.diff(
            from: library,
            to: library,
            sourceDeviceID: "iphone",
            accountScope: "scope-1",
            baseRevision: 1
        )
        XCTAssertTrue(changes.isEmpty)
        let clean = library.normalized()
        XCTAssertEqual(clean.songs.filter { $0.id == "s1" }.count, 1)
        XCTAssertEqual(clean.playlists.filter { $0.id == "p1" }.count, 1)
    }
}
