import Foundation
import XCTest
import AEFoundation
import AEOptimization
import AEIntelligence
import AEStudio
@testable import AEHostAdapters

// MARK: - Test doubles

actor MockHostBridge: AEHostBridge {
    private(set) var nowPlayingIDs: [String] = []
    private(set) var signalPaths: [AESignalPathReport] = []
    private(set) var optimizationStates: [String: AEOptimizationState] = [:]
    private(set) var logs: [AEDiagnosticEvent] = []

    func nowPlayingDidChange(_ track: AETrackDescriptor?) async {
        if let track { nowPlayingIDs.append(track.id) } else { nowPlayingIDs.append("nil") }
    }

    func signalPathDidChange(_ report: AESignalPathReport) async {
        signalPaths.append(report)
    }

    func optimizationStateDidChange(trackID: String, state: AEOptimizationState) async {
        optimizationStates[trackID] = state
    }

    func log(_ event: AEDiagnosticEvent) async {
        logs.append(event)
    }
}

final class MockPlaybackHost: AEPlaybackHosting, @unchecked Sendable {
    private let stream: AsyncStream<AERealtimeTelemetry>
    private let continuation: AsyncStream<AERealtimeTelemetry>.Continuation

    var telemetry: AsyncStream<AERealtimeTelemetry> { get async { stream } }
    private let lock = NSLock()
    private var loaded: AETrackDescriptor?

    init(report: AESignalPathReport?) {
        (stream, continuation) = AsyncStream<AERealtimeTelemetry>.makeStream()
        self.report = report
    }

    private var report: AESignalPathReport?

    func load(_ track: AETrackDescriptor, mode: AEProcessingMode) async throws(AEError) {
        lock.withLock { loaded = track }
    }

    func play() async throws(AEError) {}
    func pause() async {}
    func stop() async {}

    func seek(toSeconds seconds: Double) async {}

    func currentSignalPath() async -> AESignalPathReport? {
        lock.withLock { report }
    }

    func emit(_ telemetry: AERealtimeTelemetry) {
        continuation.yield(telemetry)
    }
}

private func makeSignalPath(trackID: String) -> AESignalPathReport {
    AESignalPathReport(
        nodes: [
            AESignalPathNode(id: "src", title: "Source", detail: "FLAC 96 kHz", role: .source),
            AESignalPathNode(id: "dec", title: "AELC v1", detail: "bit-exact", role: .decoder),
            AESignalPathNode(id: "out", title: "USB DAC", detail: "96 kHz / 24-bit", role: .hardware),
        ],
        fidelity: .unprocessedApplicationOutput,
        source: AESourceProvenance(
            sourceContainer: "flac",
            sourceCodec: "FLAC",
            sampleRate: 96_000,
            bitDepth: 24,
            channelCount: 2
        ),
        decoderName: "AELC v1",
        outputSampleRate: 96_000,
        hardwareRoute: "USB DAC"
    )
}

private func makeIntelligence(digest: String) -> AEMusicalIntelligence {
    AEMusicalIntelligence(
        contentDigest: digest,
        durationSeconds: 42,
        tempo: AETempoEstimate(
            bpm: 122,
            confidence: 0.9,
            beatConfidence: 0.88,
            swingRatio: 0.5,
            rhythmicDensity: 3.2
        ),
        beats: [0.5, 1.0, 1.5],
        key: AEKeyEstimate(tonic: "A", pitchClass: 9, mode: .minor, confidence: 0.8, camelot: "8A", openKey: "1m"),
        tuningCents: -2,
        loudness: AELoudnessMetrics(
            integratedLUFS: -9.5,
            loudnessRangeLU: 6,
            shortTermMaxLUFS: -8.5,
            momentaryMaxLUFS: -7.5,
            samplePeakDBFS: -1.2,
            truePeakDBTP: -0.8,
            crestFactorDB: 12,
            peakToLoudnessRatioDB: 2.5,
            rmsDBFS: -12
        ),
        spectral: AESpectralSummary(
            centroidHz: 2_400,
            bandwidthHz: 1_800,
            rolloff85Hz: 8_000,
            rolloff95Hz: 12_000,
            fluxMean: 0.3,
            flatnessMean: 0.12,
            contrast7: [1, 2, 3, 4, 5, 6, 7],
            harmonicPercussiveRatio: 1.4,
            mfccMean: [0.1, 0.2]
        ),
        sections: [AESection(index: 0, startSeconds: 4, endSeconds: 38, label: "A", confidence: 0.9, energy: 0.7)],
        cuePoints: [AEDJCuePoint(kind: .mixIn, timeSeconds: 4, bar: 8, confidence: 0.8)]
    )
}

// MARK: - Tests

final class HostAdapterTests: XCTestCase {

    func testPlaybackBridgeForwardsNowPlayingAndSignalPath() async throws {
        let bridge = MockHostBridge()
        let host = MockPlaybackHost(report: makeSignalPath(trackID: "t1"))
        let adapter = AEPlaybackBridge(host: host, hostBridge: bridge)
        await adapter.startForwarding()
        defer { Task { await adapter.shutdown() } }

        let track = AETrackDescriptor(id: "t1", title: "Test", artist: "Artist")
        let report = try await adapter.load(track)

        XCTAssertEqual(report?.decoderName, "AELC v1")
        let playing = await bridge.nowPlayingIDs
        let paths = await bridge.signalPaths
        XCTAssertEqual(playing, ["t1"])
        XCTAssertEqual(paths.count, 1)
        XCTAssertEqual(paths.first?.activeNodes.count, 3)

        await adapter.reportFailure(trackID: "t1", reason: "Analysis unavailable")
        let states = await bridge.optimizationStates
        let logs = await bridge.logs
        XCTAssertEqual(states["t1"], .failed(reason: "Analysis unavailable"))
        XCTAssertEqual(logs.count, 1)
    }

    func testPlaybackCommandsReachHost() async throws {
        let bridge = MockHostBridge()
        let host = MockPlaybackHost(report: makeSignalPath(trackID: "t2"))
        let adapter = AEPlaybackBridge(host: host, hostBridge: bridge)
        try await adapter.load(AETrackDescriptor(id: "t2", title: "Two"), mode: .originalAudio)
        let firstMode = await adapter.processingMode
        XCTAssertEqual(firstMode, .originalAudio)
        try await adapter.handle(.setMode(.immersive))
        let secondMode = await adapter.processingMode
        XCTAssertEqual(secondMode, .immersive)
        try await adapter.handle(.seek(12))
        try await adapter.handle(.pause)
        try await adapter.handle(.play)
        let playing = await bridge.nowPlayingIDs
        XCTAssertEqual(playing, ["t2"])
    }

    func testDiscoveryAdaptersReturnNilForUnknownContent() async {
        let index = AEIntelligenceSummaryIndex()
        await index.register(makeIntelligence(digest: "abc"))
        let adapter = AERecommendationFeatureAdapter(index: index)

        let known = await adapter.summary(forContentDigest: "abc")
        XCTAssertEqual(known?.bpm, 122)
        XCTAssertEqual(known?.camelotCode, "8A")
        XCTAssertEqual(known?.spectralCentroidHz, 2_400)
        XCTAssertEqual(known?.sectionCount, 1)
        XCTAssertEqual(known?.beatCount, 3)

        let unknown = await adapter.summary(forContentDigest: "missing")
        let unknownShuffle = await AEIntelligentShuffleAdapter(index: index).summary(forContentDigest: "missing")
        let unknownMemory = await AEMusicMemoryAdapter(index: index).summary(forContentDigest: "missing")
        XCTAssertNil(unknown)
        XCTAssertNil(unknownShuffle)
        XCTAssertNil(unknownMemory)
    }

    func testRecipeExportCarriesNoAudio() throws {
        let recipe = AEMixRecipe(
            name: "Practice",
            contentFingerprint: "deadbeef",
            stems: [
                AEStemMixSettings(id: "Vocals", gainDB: -3, pan: 0.2, position: nil),
                AEStemMixSettings(id: "Drums", gainDB: 0, isMuted: true),
            ]
        )
        let adapter = AEOpenShareRecipeAdapter()
        let data = try adapter.encoded(recipe)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("RIFF"))
        XCTAssertFalse(text.contains("samples"))
        XCTAssertFalse(text.contains("channels"))
        XCTAssertLessThan(data.count, 4_096)
        let decoded = try AEMixRecipeCodec.decode(data)
        XCTAssertEqual(decoded.stems.count, 2)
        XCTAssertEqual(decoded.contentFingerprint, "deadbeef")
    }

    func testDownloadHookFailureDoesNotThrow() async {
        let bridge = MockHostBridge()
        let hook = AEDownloadOptimizationHook(configuration: .default, hostBridge: bridge)
        let outcome = await hook.process(track: AETrackDescriptor(id: "", title: "No ID"), intelligence: nil)
        XCTAssertEqual(outcome.state, .failed)
        XCTAssertNotNil(outcome.failureReason)
    }

    func testDownloadHookSkipsWhenDisabled() async {
        let bridge = MockHostBridge()
        var configuration = AEConfiguration()
        configuration.optimization.optimizeDownloads = false
        let hook = AEDownloadOptimizationHook(configuration: configuration, hostBridge: bridge)
        let outcome = await hook.process(track: AETrackDescriptor(id: "x", title: "X"), intelligence: nil)
        XCTAssertEqual(outcome.state, .skipped)
    }

    func testDuckEnvelopeAttacksAndReleases() {
        var envelope = AEDuckEnvelope(
            configuration: AEDuckConfiguration(
                midBandReductionDB: 12,
                broadbandReductionDB: 4,
                attackMilliseconds: 5,
                holdMilliseconds: 0,
                releaseMilliseconds: 20
            )
        )
        var reductions: [Double] = []
        for _ in 0..<4_800 {
            reductions.append(envelope.midBandGainDB(isSpeaking: true, sampleRate: 48_000))
        }
        XCTAssertLessThan(reductions.last ?? 0, -6, "Ducking should approach the target reduction")
        var released = reductions.last ?? 0
        for _ in 0..<9_600 {
            released = envelope.midBandGainDB(isSpeaking: false, sampleRate: 48_000)
        }
        XCTAssertGreaterThan(released, -0.5, "Ducking should release back to unity")
    }

    func testLyricTimingScalesWithSpeed() {
        let adapter = AELyricTimingAdapter()
        let lines = [AETimedLyricLine(text: "one", startTicks: 282_240_000)]
        let slowed = adapter.rescaled(lines, playbackSpeed: 0.5)
        XCTAssertEqual(slowed.first?.startTicks, 564_480_000)
        let fast = adapter.rescaled(lines, playbackSpeed: 2)
        XCTAssertEqual(fast.first?.startTicks, 141_120_000)
        XCTAssertEqual(adapter.activeLine(in: lines, atTicks: 300_000_000)?.text, "one")
    }

    func testAdaptersAreSendable() {
        func requireSendable<T: Sendable>(_ value: T) {}
        let index = AEIntelligenceSummaryIndex()
        requireSendable(AERecommendationFeatureAdapter(index: index))
        requireSendable(AEIntelligentShuffleAdapter(index: index))
        requireSendable(AEMusicMemoryAdapter(index: index))
        requireSendable(AELyricTimingAdapter())
        requireSendable(AETransitionAdapter())
        requireSendable(AEDJAdapter())
        requireSendable(AEOpenShareRecipeAdapter())
        requireSendable(AEBackgroundUpdateAdapter())
        requireSendable(AELiveRadioAdapter())
        requireSendable(AESingStemAdapter())
    }
}
