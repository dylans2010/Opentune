#if canImport(AEScheduler) && canImport(AEPersistence)
import XCTest
import AEFoundation
import AEIntelligence
import AEOptimization
import AEPersistence
import AEScheduler

private actor RecordingRunner: AEScheduledJobRunner {
    private(set) var kinds: [String] = []
    var failingKinds: Set<String> = []

    func setFailing(_ kinds: Set<String>) { failingKinds = kinds }

    func run(_ job: AECatalogQueueItem) async throws(AEError) {
        kinds.append(job.kind)
        if failingKinds.contains(job.kind) {
            throw AEError(code: .internalFailure, message: "Stub failure for \(job.kind).")
        }
    }

    func recorded() -> [String] { kinds }
}

private struct StubAnalyzer: AEDownloadAnalyzing {
    var failing = false

    func analyze(url: URL, track: AETrackDescriptor) async throws(AEError) -> AEMusicalIntelligence {
        if failing { throw AEError(code: .internalFailure, message: "Stub analysis failed.") }
        return Self.intelligence(digest: track.provenance?.sourceDigest ?? "digest")
    }

    static func intelligence(digest: String) -> AEMusicalIntelligence {
        AEMusicalIntelligence(
            contentDigest: digest,
            durationSeconds: 180,
            tempo: AETempoEstimate(bpm: 120, confidence: 0.9, beatConfidence: 0.9, swingRatio: 0.5, rhythmicDensity: 0.4),
            beats: stride(from: 0.0, to: 12.0, by: 0.5).map { $0 },
            downbeats: [0, 2, 4, 6, 8, 10],
            loudness: AELoudnessMetrics(
                integratedLUFS: -14,
                loudnessRangeLU: 6,
                shortTermMaxLUFS: -12,
                momentaryMaxLUFS: -10,
                samplePeakDBFS: -1.2,
                truePeakDBTP: -1.0,
                crestFactorDB: 12,
                peakToLoudnessRatioDB: 13,
                rmsDBFS: -16
            )
        )
    }
}

final class SchedulerTests: XCTestCase {

    private func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ae-scheduler-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Priority tiers

    func testTriggerTiersAreDeterministic() {
        XCTAssertEqual(AEPriorityTier.resolve(trigger: .nowPlaying), .p0Critical)
        XCTAssertEqual(AEPriorityTier.resolve(trigger: .upcomingQueue(position: 3)), .p1Immediate)
        XCTAssertEqual(AEPriorityTier.resolve(trigger: .upcomingQueue(position: 9)), .p3Normal)
        XCTAssertEqual(AEPriorityTier.resolve(trigger: .newlyDownloaded), .p2High)
        XCTAssertEqual(AEPriorityTier.resolve(trigger: .userInitiated), .p2High)
        XCTAssertEqual(AEPriorityTier.resolve(trigger: .recentlyAdded), .p3Normal)
        XCTAssertEqual(AEPriorityTier.resolve(trigger: .remainingLibrary), .p4Background)
        XCTAssertEqual(AEPriorityTier.resolve(trigger: .outdatedProfile), .p4Background)
        XCTAssertLessThan(AEPriorityTier.p0Critical.rawValue, AEPriorityTier.p4Background.rawValue)
    }

    // MARK: In-memory queue

    func testQueueDeduplicatesAndClaimsInPriorityOrder() async throws {
        let queue = PersistentDeduplicatedQueue(inMemoryWithMaximumAttempts: 3)
        let first = try await queue.enqueue(kind: .optimization, tier: .p4Background, payload: Data([1]), dedupeKey: "a")
        let duplicate = try await queue.enqueue(kind: .optimization, tier: .p0Critical, payload: Data([2]), dedupeKey: "a")
        XCTAssertEqual(first, duplicate, "A repeated dedupe key must not insert a second job.")
        _ = try await queue.enqueue(kind: .optimization, tier: .p0Critical, payload: Data([3]), dedupeKey: "b")
        _ = try await queue.enqueue(kind: .optimization, tier: .p2High, payload: Data([4]), dedupeKey: "c")

        let firstPending = try await queue.claimNext()
        let firstClaim = try XCTUnwrap(firstPending)
        let secondPending = try await queue.claimNext()
        let secondClaim = try XCTUnwrap(secondPending)
        let thirdPending = try await queue.claimNext()
        let thirdClaim = try XCTUnwrap(thirdPending)
        XCTAssertEqual(firstClaim.priority, AEPriorityTier.p0Critical.rawValue)
        XCTAssertEqual(secondClaim.priority, AEPriorityTier.p2High.rawValue)
        XCTAssertEqual(thirdClaim.priority, AEPriorityTier.p4Background.rawValue)
        let exhausted = try await queue.claimNext()
        XCTAssertNil(exhausted)
    }

    func testPauseBlocksClaimsUntilResumed() async throws {
        let queue = PersistentDeduplicatedQueue(inMemoryWithMaximumAttempts: 2)
        _ = try await queue.enqueue(kind: .analysis, payload: Data(), dedupeKey: "p")
        await queue.pause()
        let pausedClaim = try await queue.claimNext()
        XCTAssertNil(pausedClaim)
        await queue.resume()
        let resumedClaim = try await queue.claimNext()
        XCTAssertNotNil(resumedClaim)
    }

    func testFailureBacksOffThenExhausts() async throws {
        let queue = PersistentDeduplicatedQueue(inMemoryWithMaximumAttempts: 2, baseDelaySeconds: 10)
        let id = try await queue.enqueue(kind: .analysis, payload: Data(), dedupeKey: "f")
        let now = Date(timeIntervalSince1970: 1_000)
        _ = try await queue.claimNext(now: now)
        let state = try await queue.fail(id: id, error: "boom", now: now)
        XCTAssertEqual(state, .pending, "The first failure must schedule a retry, not exhaust the job.")
        let backedOff = try await queue.claimNext(now: now.addingTimeInterval(1))
        XCTAssertNil(backedOff, "Backoff must hide the job until its retry time.")
        let retryClaim = try await queue.claimNext(now: now.addingTimeInterval(11))
        XCTAssertNotNil(retryClaim)
        let finalState = try await queue.fail(id: id, error: "boom again", now: now.addingTimeInterval(12))
        XCTAssertEqual(finalState, .failed)
        let retried = try await queue.retryFailed(now: now.addingTimeInterval(13))
        XCTAssertEqual(retried, 1)
        let manualRetry = try await queue.claimNext(now: now.addingTimeInterval(13))
        XCTAssertNotNil(manualRetry)
    }

    func testClaimRecoveryReturnsJobsToPending() async throws {
        let queue = PersistentDeduplicatedQueue(inMemoryWithMaximumAttempts: 2)
        let now = Date(timeIntervalSince1970: 2_000)
        _ = try await queue.enqueue(kind: .analysis, payload: Data(), dedupeKey: "r", now: now)
        let claimed = try await queue.claimNext(now: now)
        XCTAssertNotNil(claimed)
        let recovered = try await queue.recoverClaims(olderThan: 0, now: now.addingTimeInterval(1))
        XCTAssertEqual(recovered, 1)
        let status = try await queue.status()
        XCTAssertEqual(status.claimed, 0)
        XCTAssertEqual(status.pending, 1)
    }

    // MARK: SQLite persistence

    func testSQLiteQueueSurvivesRestart() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try AEPersistenceStore(root: root)
        let catalog = await store.catalog
        let queue = PersistentDeduplicatedQueue(catalog: catalog)
        let backend = await queue.backendDescription
        XCTAssertEqual(backend, "SQLite WAL catalog")
        _ = try await queue.enqueue(kind: .optimization, tier: .p1Immediate, payload: Data([9]), dedupeKey: "restart")
        _ = try await queue.enqueue(kind: .optimization, tier: .p1Immediate, payload: Data([9]), dedupeKey: "restart")

        let reopened = PersistentDeduplicatedQueue(catalog: catalog)
        let status = try await reopened.status()
        XCTAssertEqual(status.pending, 1, "Deduplication and persistence must both hold across instances.")

        let pendingClaim = try await reopened.claimNext()
        let claimed = try XCTUnwrap(pendingClaim)
        XCTAssertEqual(claimed.kind, AEQueueJobKind.optimization.rawValue)
        try await reopened.complete(id: claimed.id)
        let after = try await reopened.status()
        XCTAssertEqual(after.completed, 1)
        await store.close()
    }

    // MARK: Governor

    func testGovernorDefersHeavyWorkUnderPressure() {
        let critical = ThermalBatteryGovernor(snapshot: .init(thermal: .critical))
        XCTAssertEqual(critical.decision().action, .stop)

        let serious = ThermalBatteryGovernor(snapshot: .init(thermal: .serious))
        XCTAssertEqual(serious.decision().action, .deferred)

        let lowPower = ThermalBatteryGovernor(snapshot: .init(isLowPowerMode: true))
        XCTAssertEqual(lowPower.decision().action, .deferred)

        let chargingOnly = ThermalBatteryGovernor(snapshot: .init(isCharging: false, chargingOnly: true))
        XCTAssertEqual(chargingOnly.decision().action, .deferred)

        let lowDisk = ThermalBatteryGovernor(snapshot: .init(freeDiskBytes: 500_000_000))
        XCTAssertEqual(lowDisk.decision().action, .stop)

        let normal = ThermalBatteryGovernor(snapshot: .init(thermal: .nominal, freeDiskBytes: 10_000_000_000))
        XCTAssertEqual(normal.decision().action, .run)
    }

    // MARK: Worker

    func testWorkerDrainsInPriorityOrder() async throws {
        let queue = PersistentDeduplicatedQueue(inMemoryWithMaximumAttempts: 2)
        _ = try await queue.enqueue(kind: .analysis, tier: .p4Background, payload: Data(), dedupeKey: "w4")
        _ = try await queue.enqueue(kind: .waveform, tier: .p2High, payload: Data(), dedupeKey: "w2")
        _ = try await queue.enqueue(kind: .optimization, tier: .p0Critical, payload: Data(), dedupeKey: "w0")
        let runner = RecordingRunner()
        let worker = AEIncrementalOptimizationWorker(
            queue: queue,
            governor: ThermalBatteryGovernor(snapshot: .init(freeDiskBytes: 10_000_000_000)),
            runner: runner
        )
        let summary = await worker.drain(maximumJobs: 10)
        XCTAssertEqual(summary.completed, 3)
        XCTAssertEqual(summary.failed, 0)
        let recorded = await runner.recorded()
        XCTAssertEqual(recorded, [
            AEQueueJobKind.optimization.rawValue,
            AEQueueJobKind.waveform.rawValue,
            AEQueueJobKind.analysis.rawValue,
        ])
    }

    func testWorkerStopsWhenGovernorDefers() async throws {
        let queue = PersistentDeduplicatedQueue(inMemoryWithMaximumAttempts: 2)
        _ = try await queue.enqueue(kind: .analysis, payload: Data(), dedupeKey: "stop")
        let runner = RecordingRunner()
        let worker = AEIncrementalOptimizationWorker(
            queue: queue,
            governor: ThermalBatteryGovernor(snapshot: .init(thermal: .serious)),
            runner: runner
        )
        let summary = await worker.drain(maximumJobs: 5)
        XCTAssertTrue(summary.skippedBecauseOfGovernor)
        XCTAssertEqual(summary.completed, 0)
        let recorded = await runner.recorded()
        XCTAssertEqual(recorded, [])
    }

    func testWorkerRecordsFailuresWithoutStopping() async throws {
        let queue = PersistentDeduplicatedQueue(inMemoryWithMaximumAttempts: 2)
        _ = try await queue.enqueue(kind: .analysis, tier: .p0Critical, payload: Data(), dedupeKey: "bad")
        _ = try await queue.enqueue(kind: .waveform, tier: .p1Immediate, payload: Data(), dedupeKey: "good")
        let runner = RecordingRunner()
        await runner.setFailing([AEQueueJobKind.analysis.rawValue])
        let worker = AEIncrementalOptimizationWorker(
            queue: queue,
            governor: ThermalBatteryGovernor(snapshot: .init(freeDiskBytes: 10_000_000_000)),
            runner: runner
        )
        let summary = await worker.drain(maximumJobs: 5)
        XCTAssertEqual(summary.completed, 1)
        XCTAssertEqual(summary.failed, 1)
        let status = try await queue.status()
        XCTAssertEqual(status.pending, 1, "The failed job must remain queued for its retry.")
    }

    // MARK: Download hook

    func testDownloadHookMarksOptimizedOnlyWithRequiredEvidence() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("track.wav")
        var bytes = Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WAVEfmt ".utf8)
        bytes.append(contentsOf: [16, 0, 0, 0, 1, 0, 2, 0, 0x44, 0xAC, 0, 0, 0x10, 0xB1, 2, 0, 4, 0, 16, 0, 0, 0])
        try Data(bytes).write(to: file)

        let track = AETrackDescriptor(
            id: "track-1",
            title: "Fixture",
            provenance: AESourceProvenance(
                sourceContainer: "wav",
                sourceCodec: "LPCM",
                sampleRate: 44_100,
                bitDepth: 16,
                channelCount: 2,
                sourceDigest: "digest-fixture"
            )
        )
        let hook = AEDownloadOptimizationHook(analyzer: StubAnalyzer())
        let report = await hook.process(track: track, url: file)
        XCTAssertTrue(report.downloadSucceeded)
        let names = report.stages.map(\.name)
        XCTAssertEqual(names, AEDownloadStageName.allCases, "Every documented stage must be reported in order.")
        XCTAssertEqual(report.state, .optimized, "All required evidence is present: \(report.failedRequiredStages)")
        XCTAssertEqual(report.stages.first { $0.name == .markOptimized }?.outcome, .succeeded)

        // Optional providers are absent: those stages must be skipped, not fabricated.
        XCTAssertEqual(report.stages.first { $0.name == .lyrics }?.outcome, .skipped)
        XCTAssertEqual(report.stages.first { $0.name == .stems }?.outcome, .skipped)
        XCTAssertEqual(report.stages.first { $0.name == .container }?.outcome, .skipped)
    }

    func testDownloadHookKeepsDownloadWhenAnalysisFails() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("track.wav")
        try Data(Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WAVE".utf8)).write(to: file)
        let track = AETrackDescriptor(
            id: "track-2",
            title: "Fixture",
            provenance: AESourceProvenance(
                sourceContainer: "wav",
                sourceCodec: "LPCM",
                sampleRate: 44_100,
                bitDepth: 16,
                channelCount: 2
            )
        )
        let hook = AEDownloadOptimizationHook(analyzer: StubAnalyzer(failing: true))
        let report = await hook.process(track: track, url: file)
        XCTAssertTrue(report.downloadSucceeded, "Optional post-processing must never fail the download.")
        XCTAssertNotEqual(report.state, .optimized)
        XCTAssertEqual(report.stages.first { $0.name == .analyze }?.outcome, .failed)
        XCTAssertEqual(report.stages.first { $0.name == .markOptimized }?.outcome, .failed)
    }

    func testDownloadHookRejectsUnreadableFile() async {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).wav")
        let hook = AEDownloadOptimizationHook(analyzer: StubAnalyzer())
        let report = await hook.process(track: AETrackDescriptor(id: "missing", title: "Missing"), url: missing)
        XCTAssertFalse(report.downloadSucceeded)
        XCTAssertEqual(report.stages.map(\.name), [.validateFile])
    }

    // MARK: Scheduler facade

    func testLibrarySchedulerTracksQueueAndPause() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = RecordingRunner()
        let scheduler = try await AELibraryScheduler(
            root: root,
            governor: ThermalBatteryGovernor(snapshot: .init(freeDiskBytes: 10_000_000_000)),
            runner: runner
        )
        let track = AETrackDescriptor(
            id: "library-track",
            title: "Library Track",
            provenance: AESourceProvenance(
                sourceContainer: "flac",
                sourceCodec: "FLAC",
                sampleRate: 44_100,
                bitDepth: 16,
                channelCount: 2,
                sourceDigest: "library-digest"
            )
        )
        _ = try await scheduler.enqueueOptimization(for: track, trigger: .newlyDownloaded)
        _ = try await scheduler.enqueueOptimization(for: track, trigger: .recentlyAdded)
        var status = try await scheduler.status()
        XCTAssertEqual(status.queue.pending, 1, "The same content must not be queued twice.")

        await scheduler.pause()
        let drained = await scheduler.start(maximumJobs: 4)
        XCTAssertEqual(drained.completed, 0)
        await scheduler.resume()

        let summary = await scheduler.start(maximumJobs: 4)
        XCTAssertEqual(summary.completed, 1)
        status = try await scheduler.status()
        XCTAssertEqual(status.queue.completed, 1)
        XCTAssertEqual(status.totalCompleted, 1)
        let recorded = await runner.recorded()
        XCTAssertEqual(recorded, [AEQueueJobKind.optimization.rawValue])
    }
}
#endif
