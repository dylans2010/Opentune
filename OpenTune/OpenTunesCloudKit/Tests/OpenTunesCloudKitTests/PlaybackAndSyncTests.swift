import XCTest
@testable import OpenTunesCloudKit

final class PlaybackSnapshotTests: XCTestCase {
    private let device = DeviceID.generate()
    private let session = try! SessionID(validating: "ses_" + UUID().uuidString.lowercased())

    private func snapshot(isPlaying: Bool = true, position: Double = 30, updatedAt: Date = Date()) -> PlaybackSnapshot {
        PlaybackSnapshot(
            deviceID: device,
            deviceName: "iPhone",
            platform: .iOS,
            sessionID: session,
            track: PlaybackTrack(id: "song", title: "Song", artist: "Artist", durationSeconds: 200),
            isPlaying: isPlaying,
            positionSeconds: position,
            durationSeconds: 200,
            revision: CloudRevision(3),
            updatedAt: updatedAt
        )
    }

    func testPositionIsExtrapolatedRatherThanPolled() {
        let updated = Date(timeIntervalSince1970: 1_000)
        let state = snapshot(position: 30, updatedAt: updated)
        XCTAssertEqual(state.extrapolatedPosition(at: updated.addingTimeInterval(10)), 40, accuracy: 0.001)
        // Clamped to the track duration.
        XCTAssertEqual(state.extrapolatedPosition(at: updated.addingTimeInterval(500)), 200, accuracy: 0.001)
    }

    func testPausedSnapshotDoesNotAdvance() {
        let updated = Date(timeIntervalSince1970: 1_000)
        let state = snapshot(isPlaying: false, position: 30, updatedAt: updated)
        XCTAssertEqual(state.extrapolatedPosition(at: updated.addingTimeInterval(60)), 30, accuracy: 0.001)
    }

    func testStaleSessionsAreDetected() {
        let state = snapshot(updatedAt: Date(timeIntervalSince1970: 1_000))
        XCTAssertTrue(state.isStale(at: Date(timeIntervalSince1970: 2_000), staleAfter: 90))
        XCTAssertFalse(state.isStale(at: Date(timeIntervalSince1970: 1_050), staleAfter: 90))
    }

    func testRegistryKeepsNewestRevisionOnly() async {
        let registry = LivePlaybackRegistry()
        _ = await registry.apply(snapshot(position: 50, updatedAt: Date()))
        let older = snapshot(position: 10, updatedAt: Date().addingTimeInterval(-30))
        let applied = await registry.apply(older)
        XCTAssertEqual(applied.positionSeconds, 50)
        let stored = await registry.snapshot(for: device)
        XCTAssertEqual(stored?.positionSeconds, 50)
    }

    func testOwningDeviceIsTheNewestPlayingDevice() async {
        let registry = LivePlaybackRegistry()
        let second = DeviceID.generate()
        let secondSession = try! SessionID(validating: "ses_" + UUID().uuidString.lowercased())
        _ = await registry.apply(snapshot(isPlaying: true, position: 10, updatedAt: Date()))
        _ = await registry.apply(PlaybackSnapshot(
            deviceID: second,
            deviceName: "Mac",
            platform: .macOS,
            sessionID: secondSession,
            isPlaying: true,
            positionSeconds: 20,
            revision: CloudRevision(4),
            updatedAt: Date().addingTimeInterval(1)
        ))
        let owner = await registry.owningDevice()
        XCTAssertEqual(owner, second)
    }

    func testTimestampExtrapolationSurvivesEncoding() throws {
        let state = snapshot(position: 12, updatedAt: Date(timeIntervalSince1970: 1_000))
        let data = try CloudCoding.encode(state)
        let decoded = try CloudCoding.decode(PlaybackSnapshot.self, from: data)
        XCTAssertEqual(decoded.deviceID, state.deviceID)
        XCTAssertEqual(decoded.extrapolatedPosition(at: Date(timeIntervalSince1970: 1_010)), 22, accuracy: 0.001)
    }
}

final class RemoteCommandTests: XCTestCase {
    private let account = try! OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())
    private let source = DeviceID.generate()
    private let target = DeviceID.generate()
    private let session = try! SessionID(validating: "ses_" + UUID().uuidString.lowercased())

    private func command(_ type: RemoteCommandType, parameters: RemoteCommandParameters = RemoteCommandParameters(), ttl: TimeInterval = 30, createdAt: Date = Date()) -> RemoteCommand {
        RemoteCommand(
            accountID: account,
            sourceDeviceID: source,
            targetDeviceID: target,
            sessionID: session,
            type: type,
            parameters: parameters,
            createdAt: createdAt,
            timeToLive: ttl
        )
    }

    func testExpiredCommandIsRejected() {
        let past = Date().addingTimeInterval(-120)
        let cmd = command(.pause, ttl: 30, createdAt: past)
        XCTAssertNotNil(cmd.validate(for: target))
        XCTAssertEqual(cmd.validate(for: target), .operationExpired)
    }

    func testCommandForAnotherDeviceIsUnauthorized() {
        let cmd = command(.play)
        XCTAssertEqual(cmd.validate(for: DeviceID.generate()), .permissionDenied)
    }

    func testInvalidSeekIsRejected() {
        let cmd = command(.seek, parameters: RemoteCommandParameters(positionSeconds: -5))
        XCTAssertNotNil(cmd.validate(for: target))
    }

    func testLedgerExecutesEachCommandAtMostOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ledger = RemoteCommandLedger(accountID: account, paths: CloudPaths(root: root))
        let cmd = command(.next)
        let first = try await ledger.admit(cmd, target: target)
        XCTAssertEqual(first.verdict, .accepted)
        let second = try await ledger.admit(cmd, target: target)
        XCTAssertEqual(second.verdict, .duplicate)
        XCTAssertFalse(second.shouldExecute)

        // Replay protection survives a restart.
        let reloaded = RemoteCommandLedger(accountID: account, paths: CloudPaths(root: root))
        let third = try await reloaded.admit(cmd, target: target)
        XCTAssertEqual(third.verdict, .duplicate)
    }

    func testAcknowledgementRecordsActualState() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ledger = RemoteCommandLedger(accountID: account, paths: CloudPaths(root: root))
        let cmd = command(.pause)
        _ = try await ledger.admit(cmd, target: target)
        try await ledger.acknowledge(cmd.id, state: .acknowledged)
        let state = await ledger.acknowledgement(for: cmd.id)
        XCTAssertEqual(state, .acknowledged)
    }
}

final class HandoffTests: XCTestCase {
    private let account = try! OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())
    private let origin = DeviceID.generate()
    private let destination = DeviceID.generate()
    private let sessionID = try! SessionID(validating: "ses_" + UUID().uuidString.lowercased())

    private func handoffSession() -> HandoffSession {
        HandoffSession(
            accountID: account,
            originDeviceID: origin,
            destinationDeviceID: destination,
            sessionID: sessionID,
            track: PlaybackTrack(id: "s", title: "Song", artist: "Artist"),
            positionSeconds: 42,
            queue: [PlaybackTrack(id: "s", title: "Song", artist: "Artist")],
            shuffleEnabled: false,
            repeatMode: .off
        )
    }

    private actor FakeHandoffTransport: PlaybackHandoffTransport {
        enum Failure: Error { case prepare, start, confirm }
        var prepareFails = false
        var startFails = false
        var ackState: RemoteCommandState = .acknowledged
        var confirmResult = true
        var resumeCalled = false
        var pauseCalled = false

        func setPrepareFails(_ value: Bool) { prepareFails = value }
        func setStartFails(_ value: Bool) { startFails = value }
        func setAckState(_ value: RemoteCommandState) { ackState = value }
        func setConfirmResult(_ value: Bool) { confirmResult = value }
        func didResume() -> Bool { resumeCalled }
        func didPause() -> Bool { pauseCalled }

        func prepareHandoff(_ session: HandoffSession) async throws {
            if prepareFails { throw Failure.prepare }
        }
        func startPlayback(_ session: HandoffSession) async throws -> RemoteCommandAck {
            if startFails { throw Failure.start }
            return RemoteCommandAck(commandID: "cmd", state: ackState)
        }
        func pauseSource(deviceID: DeviceID, sessionID: SessionID) async throws { pauseCalled = true }
        func resumeSource(deviceID: DeviceID, sessionID: SessionID) async throws { resumeCalled = true }
        func confirmPlayback(session: HandoffSession) async throws -> Bool { confirmResult }
    }

    func testSuccessfulHandoffRequiresAcknowledgementAndConfirmation() async {
        let transport = FakeHandoffTransport()
        let coordinator = PlaybackHandoffCoordinator(transport: transport)
        let outcome = await coordinator.handoff(handoffSession())
        XCTAssertTrue(outcome.didComplete)
        let paused = await transport.didPause()
        XCTAssertTrue(paused)
    }

    func testFailedDestinationPreparationNeverPausesSource() async {
        let transport = FakeHandoffTransport()
        await transport.setPrepareFails(true)
        let coordinator = PlaybackHandoffCoordinator(transport: transport)
        let outcome = await coordinator.handoff(handoffSession())
        XCTAssertFalse(outcome.didComplete)
        let paused = await transport.didPause()
        XCTAssertFalse(paused)
    }

    func testDestinationThatCannotPlayRollsBackToSource() async {
        let transport = FakeHandoffTransport()
        await transport.setAckState(.failed)
        let coordinator = PlaybackHandoffCoordinator(transport: transport)
        let outcome = await coordinator.handoff(handoffSession())
        XCTAssertFalse(outcome.didComplete)
        if case .rolledBack = outcome {} else { XCTFail("Expected a rollback, got \(outcome).") }
        let resumed = await transport.didResume()
        XCTAssertTrue(resumed)
    }

    func testUnconfirmedPlaybackIsNotReportedAsSuccess() async {
        let transport = FakeHandoffTransport()
        await transport.setConfirmResult(false)
        let coordinator = PlaybackHandoffCoordinator(transport: transport)
        let outcome = await coordinator.handoff(handoffSession())
        XCTAssertFalse(outcome.didComplete)
        let resumed = await transport.didResume()
        XCTAssertTrue(resumed)
    }
}

final class SyncEngineTests: XCTestCase {
    private let account = try! OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())

    private func makePaths() -> CloudPaths {
        CloudPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    private actor TestTransport: CloudSyncTransport {
        var pages: [SyncChangePage]
        var pushedOperations: [SyncPushOperation] = []
        var failure: CloudError?
        var rejectAll = false

        init(pages: [SyncChangePage]) { self.pages = pages }
        func setFailure(_ error: CloudError?) { failure = error }
        func setRejectAll(_ value: Bool) { rejectAll = value }
        func pushed() -> [SyncPushOperation] { pushedOperations }

        func pullChanges(cursor: String?, limit: Int) async throws -> SyncChangePage {
            if let failure { throw failure }
            if pages.isEmpty {
                return SyncChangePage(changes: [], nextCursor: cursor, hasMore: false, serverRevision: CloudRevision(0))
            }
            return pages.removeFirst()
        }

        func pushOperations(_ operations: [SyncPushOperation]) async throws -> SyncPushReceipt {
            if let failure { throw failure }
            pushedOperations.append(contentsOf: operations)
            if rejectAll {
                return SyncPushReceipt(
                    accepted: [],
                    rejected: operations.map { .init(id: $0.id, code: "invalid", message: "Rejected") },
                    serverRevision: CloudRevision(1)
                )
            }
            return SyncPushReceipt(
                accepted: operations.map { .init(id: $0.id, revision: CloudRevision(1)) },
                rejected: [],
                serverRevision: CloudRevision(1)
            )
        }

        func status() async throws -> SyncStatusResponse {
            if let failure { throw failure }
            return SyncStatusResponse(serverRevision: CloudRevision(1), pendingDeviceOperations: 0)
        }
    }

    private actor RecordingApplier: CloudChangeApplying {
        var applied: [SyncChange] = []
        func applyRemoteChange(_ change: SyncChange) async throws { applied.append(change) }
        func changes() -> [SyncChange] { applied }
    }

    private func makeEngine(transport: TestTransport, applier: RecordingApplier, paths: CloudPaths) async -> CloudSyncEngine {
        let outbox = SyncOutbox(accountID: account, paths: paths)
        let checkpoints = SyncCheckpointStore(accountID: account, paths: paths)
        let tombstones = TombstoneStore(accountID: account, paths: paths)
        return CloudSyncEngine(
            accountID: account,
            transport: transport,
            applier: applier,
            outbox: outbox,
            checkpoints: checkpoints,
            tombstones: tombstones
        )
    }

    func testPushedOperationsAreRemovedOnlyAfterAcceptance() async throws {
        let paths = makePaths()
        let transport = TestTransport(pages: [])
        let applier = RecordingApplier()
        let engine = await makeEngine(transport: transport, applier: applier, paths: paths)

        try await engine.enqueue(category: .settings, recordID: "account-settings", action: .upsert, payload: Data("{}".utf8))
        let before = await engine.pendingOperationCount()
        XCTAssertEqual(before, 1)

        let report = try await engine.syncNow()
        XCTAssertEqual(report.pushed, 1)
        let after = await engine.pendingOperationCount()
        XCTAssertEqual(after, 0)
    }

    func testRejectedOperationIsNotRetriedForever() async throws {
        let paths = makePaths()
        let transport = TestTransport(pages: [])
        await transport.setRejectAll(true)
        let applier = RecordingApplier()
        let engine = await makeEngine(transport: transport, applier: applier, paths: paths)

        try await engine.enqueue(category: .library, recordID: "library", action: .upsert, payload: Data("{}".utf8))
        let report = try await engine.syncNow()
        XCTAssertEqual(report.rejected, 1)
        let pending = await engine.pendingOperationCount()
        XCTAssertEqual(pending, 0)
    }

    func testPullAppliesChangesAndCheckpointsCursor() async throws {
        let paths = makePaths()
        let change = SyncChange(
            sequence: 5,
            category: SyncCategory.settings.rawValue,
            recordID: SyncCategory.settingsRecordID,
            action: .upsert,
            revision: CloudRevision(5),
            payload: Data("{\"a\":1}".utf8),
            updatedAt: Date(timeIntervalSince1970: 1_000)
        )
        let page = SyncChangePage(changes: [change], nextCursor: "5", hasMore: false, serverRevision: CloudRevision(5))
        let transport = TestTransport(pages: [page])
        let applier = RecordingApplier()
        let engine = await makeEngine(transport: transport, applier: applier, paths: paths)

        let report = try await engine.syncNow()
        XCTAssertEqual(report.applied, 1)
        let applied = await applier.changes()
        XCTAssertEqual(applied.count, 1)
        let checkpoint = await SyncCheckpointStore(accountID: account, paths: paths).current()
        XCTAssertEqual(checkpoint.cursor, "5")
        XCTAssertEqual(checkpoint.lastAppliedSequence, 5)
    }

    func testDuplicateChangeIsNotAppliedTwice() async throws {
        let paths = makePaths()
        let change = SyncChange(
            sequence: 3,
            category: SyncCategory.playlist.rawValue,
            recordID: "p1",
            action: .upsert,
            revision: CloudRevision(3),
            payload: Data("{}".utf8),
            updatedAt: Date()
        )
        let firstPage = SyncChangePage(changes: [change], nextCursor: "3", hasMore: false, serverRevision: CloudRevision(3))
        let transport = TestTransport(pages: [firstPage, firstPage])
        let applier = RecordingApplier()
        let engine = await makeEngine(transport: transport, applier: applier, paths: paths)

        _ = try await engine.syncNow()
        _ = try await engine.syncNow()
        let applied = await applier.changes()
        XCTAssertEqual(applied.count, 1)
    }

    func testTombstoneSuppressesStaleResurrection() async throws {
        let paths = makePaths()
        let tombstoneStore = TombstoneStore(accountID: account, paths: paths)
        try await tombstoneStore.record(CloudTombstone(
            category: SyncCategory.playlist.rawValue,
            recordID: "deleted",
            deletedAt: Date(timeIntervalSince1970: 2_000),
            revision: CloudRevision(8)
        ))

        let stale = SyncChange(
            sequence: 1,
            category: SyncCategory.playlist.rawValue,
            recordID: "deleted",
            action: .upsert,
            revision: CloudRevision(2),
            payload: Data("{}".utf8),
            updatedAt: Date(timeIntervalSince1970: 1_000)
        )
        let page = SyncChangePage(changes: [stale], nextCursor: "1", hasMore: false, serverRevision: CloudRevision(2))
        let transport = TestTransport(pages: [page])
        let applier = RecordingApplier()
        let outbox = SyncOutbox(accountID: account, paths: paths)
        let checkpoints = SyncCheckpointStore(accountID: account, paths: paths)
        let engine = CloudSyncEngine(
            accountID: account,
            transport: transport,
            applier: applier,
            outbox: outbox,
            checkpoints: checkpoints,
            tombstones: tombstoneStore
        )

        let report = try await engine.syncNow()
        XCTAssertEqual(report.suppressed, 1)
        XCTAssertEqual(report.applied, 0)
        let applied = await applier.changes()
        XCTAssertTrue(applied.isEmpty)
    }

    func testOfflineFailureKeepsPendingOperations() async throws {
        let paths = makePaths()
        let transport = TestTransport(pages: [])
        await transport.setFailure(.network)
        let applier = RecordingApplier()
        let engine = await makeEngine(transport: transport, applier: applier, paths: paths)

        try await engine.enqueue(category: .library, recordID: "library", action: .upsert, payload: Data("{}".utf8))
        do {
            _ = try await engine.syncNow()
            XCTFail("Expected the sync to fail while offline.")
        } catch {}
        let pending = await engine.pendingOperationCount()
        XCTAssertEqual(pending, 1)
        let status = await engine.status
        XCTAssertEqual(status, .offline)
    }

    func testOutboxCoalescesRepeatedEditsAndDeletes() async throws {
        let paths = makePaths()
        let outbox = SyncOutbox(accountID: account, paths: paths)
        _ = try await outbox.enqueue(category: .settings, recordID: "account-settings", action: .upsert, payload: Data("1".utf8))
        _ = try await outbox.enqueue(category: .settings, recordID: "account-settings", action: .upsert, payload: Data("2".utf8))
        let afterEdits = await outbox.pendingCount
        XCTAssertEqual(afterEdits, 1)
        _ = try await outbox.enqueue(category: .settings, recordID: "account-settings", action: .delete)
        let operations = await outbox.allPending()
        XCTAssertEqual(operations.count, 1)
        XCTAssertEqual(operations.first?.action, .delete)
        XCTAssertNil(operations.first?.payload)
    }

    func testConflictPoliciesAreCategorySpecific() {
        XCTAssertEqual(SyncConflictPolicies.policy(for: SyncCategory.settings.rawValue), .fieldLevelMerge)
        XCTAssertEqual(SyncConflictPolicies.policy(for: SyncCategory.listeningEvents.rawValue), .appendOnlyEvents)
        XCTAssertEqual(SyncConflictPolicies.policy(for: SyncCategory.playlist.rawValue), .stablePlaylistOrder)
        XCTAssertEqual(SyncConflictPolicies.policy(for: SyncCategory.intelligenceSnapshot.rawValue), .snapshotRevision)
        XCTAssertEqual(SyncConflictPolicies.policy(for: SyncCategory.library.rawValue), .serverRevision)
    }
}

final class RestorationTests: XCTestCase {
    private let account = try! OpenTunesUserID(validating: "otu_" + UUID().uuidString.lowercased())

    private actor Runner: RestorationStageRunning {
        var failures: Set<RestorationStage> = []
        var completed: [RestorationStage] = []
        var delay: TimeInterval = 0

        func fail(_ stage: RestorationStage) { failures.insert(stage) }
        func succeeded() -> [RestorationStage] { completed }

        func run(stage: RestorationStage) async throws {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if failures.contains(stage) { throw CloudError.network }
            completed.append(stage)
        }
    }

    func testRestorationCompletesWhenEveryStageRuns() async {
        let paths = CloudPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let runner = Runner()
        let coordinator = AccountRestorationCoordinator(accountID: account, runner: runner, paths: paths)
        let result = await coordinator.restore()
        XCTAssertEqual(result.outcome, .completed)
        XCTAssertTrue(result.progress.isComplete)
        XCTAssertEqual(result.progress.fraction, 1)
    }

    func testRestorationStopsAtFailingStageAndResumesFromCheckpoint() async {
        let paths = CloudPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let runner = Runner()
        await runner.fail(.listeningHistory)
        let coordinator = AccountRestorationCoordinator(accountID: account, runner: runner, paths: paths)

        let first = await coordinator.restore()
        XCTAssertEqual(first.outcome, .partiallyCompleted)
        XCTAssertEqual(first.failedStage, .listeningHistory)
        XCTAssertTrue(first.progress.isUsable, "Essential data completed before the failure.")

        // A fresh coordinator (relaunch) resumes and skips completed stages.
        let resumedRunner = Runner()
        let resumed = AccountRestorationCoordinator(accountID: account, runner: resumedRunner, paths: paths)
        let result = await resumed.restore()
        XCTAssertEqual(result.outcome, .completed)
        let rerun = await resumedRunner.succeeded()
        XCTAssertFalse(rerun.contains(.settings))
        XCTAssertFalse(rerun.contains(.musicIntelligence), "Completed stages are not repeated after a relaunch.")
        XCTAssertTrue(rerun.contains(.listeningHistory), "Resume starts at the stage that failed.")
    }

    func testPartialRestorationIsNeverReportedUsableWhenEssentialsMissing() async {
        let paths = CloudPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let runner = Runner()
        await runner.fail(.playlists)
        let coordinator = AccountRestorationCoordinator(accountID: account, runner: runner, paths: paths)
        let result = await coordinator.restore()
        XCTAssertEqual(result.outcome, .partiallyCompleted)
        XCTAssertFalse(result.progress.isUsable)
    }
}

final class CloudErrorMappingTests: XCTestCase {
    func testRevokedSessionIsDistinguishedFromGenericForbidden() {
        let revoked = CloudAPIClient.mapError(status: 403, data: Data("{\"error\":{\"code\":\"session-revoked\",\"message\":\"gone\"}}".utf8))
        XCTAssertEqual(revoked, .sessionRevoked)
        let forbidden = CloudAPIClient.mapError(status: 403, data: Data())
        XCTAssertEqual(forbidden, .permissionDenied)
    }

    func testServerErrorsKeepStatusCodeButNeverEchoPayloadSecrets() {
        let mapped = CloudAPIClient.mapError(status: 500, data: Data("{\"error\":{\"code\":\"boom\"}}".utf8))
        XCTAssertEqual(mapped, .server(status: 500, code: "boom"))
        XCTAssertFalse(mapped.localizedDescription.contains("boom"))
    }
}
