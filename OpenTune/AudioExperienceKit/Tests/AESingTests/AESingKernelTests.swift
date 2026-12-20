import XCTest
@testable import AudioExperienceKit

final class AESingKernelTests: XCTestCase {
    private let sampleRate = 44_100.0

    private func makeMixer(origCapacity: Int = 4096, procCapacity: Int = 4096) throws -> AESingAudioMixer {
        let original = try XCTUnwrap(AESingRingBuffer(capacityFrames: origCapacity, channels: 2))
        let processed = try XCTUnwrap(AESingRingBuffer(capacityFrames: procCapacity, channels: 4))
        return try XCTUnwrap(AESingAudioMixer(original: original, processed: processed, sampleRate: sampleRate))
    }

    private func pushConstant(_ mixer: AESingAudioMixer, frames: Int, original: Float, vocal: Float, instrumental: Float) {
        let oL = [Float](repeating: original, count: frames)
        let oR = [Float](repeating: original * 0.5, count: frames)
        _ = mixer.original.write(left: oL, right: oR, frames: frames)
        let vL = [Float](repeating: vocal, count: frames)
        let vR = [Float](repeating: vocal * 0.5, count: frames)
        let iL = [Float](repeating: instrumental, count: frames)
        let iR = [Float](repeating: instrumental * 0.5, count: frames)
        _ = mixer.processed.write(vocalL: vL, vocalR: vR, instrumentalL: iL, instrumentalR: iR, frames: frames)
    }

    private func render(_ mixer: AESingAudioMixer, frames: Int) -> (left: [Float], right: [Float]) {
        var left = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        left.withUnsafeMutableBufferPointer { lb in
            right.withUnsafeMutableBufferPointer { rb in
                mixer.process(outputLeft: lb.baseAddress!, outputRight: rb.baseAddress!, frames: frames)
            }
        }
        return (left, right)
    }

    func testRingWrapsAndReportsCounts() throws {
        let ring = try XCTUnwrap(AESingRingBuffer(capacityFrames: 8, channels: 2))
        let first = [Float](repeating: 1, count: 6)
        let second = [Float](repeating: 2, count: 6)
        XCTAssertEqual(ring.write(left: first, right: first, frames: 6), 6)
        XCTAssertEqual(ring.availableFrames, 6)
        XCTAssertEqual(ring.write(left: second, right: second, frames: 6), 2)
        XCTAssertEqual(ring.writtenFrames, 8)
        XCTAssertEqual(ring.discard(frames: 5), 5)
        XCTAssertEqual(ring.availableFrames, 3)
        XCTAssertEqual(ring.write(left: second, right: second, frames: 6), 5)
        XCTAssertEqual(ring.writtenFrames, 13)
        ring.reset()
        XCTAssertEqual(ring.availableFrames, 0)
        XCTAssertEqual(ring.writtenFrames, 0)
    }

    func testStartsOnOriginalThenCrossfadesToProcessed() throws {
        let mixer = try makeMixer()
        pushConstant(mixer, frames: 4096, original: 0.4, vocal: 0.2, instrumental: 0.1)
        mixer.setVocalGain(0.5)
        mixer.setCrossfadeMilliseconds(10)
        // Lead frames are 1024; first callback activates and crossfades over ~441 frames.
        let out = render(mixer, frames: 2048)
        XCTAssertTrue(mixer.isProcessedAudioActive)
        // Original at 0.4; processed at 0.1 + 0.2*0.5 = 0.2.
        XCTAssertEqual(out.left[2000], 0.2, accuracy: 0.01)
        XCTAssertEqual(out.right[2000], 0.1, accuracy: 0.01)
        XCTAssertEqual(mixer.underrunCount, 0)
    }

    func testVocalIntensityChangesWithoutReinference() throws {
        let mixer = try makeMixer()
        pushConstant(mixer, frames: 4096, original: 0.5, vocal: 0.4, instrumental: 0.2)
        mixer.setCrossfadeMilliseconds(0)
        mixer.setVocalGain(0.0)
        let low = render(mixer, frames: 2048)
        // Let gain settle at 0: instrumental only = 0.2.
        XCTAssertEqual(low.left[1500], 0.2, accuracy: 0.02)

        pushConstant(mixer, frames: 2048, original: 0.5, vocal: 0.4, instrumental: 0.2)
        mixer.setVocalGain(0.5)
        let mid = render(mixer, frames: 2048)
        // Gain smoothing approaches 0.2 + 0.4*0.5 = 0.4.
        XCTAssertGreaterThan(mid.left[2000], 0.33)
        XCTAssertLessThan(mid.left[2000], 0.41)
    }

    func testMaximumIntensityBypassesToOriginal() throws {
        let mixer = try makeMixer()
        let frames = 8192
        // Deliberately different processed sum to prove bypass is latency-aligned original.
        pushConstant(mixer, frames: frames, original: 0.45, vocal: 0.1, instrumental: 0.05)
        mixer.setVocalGain(1.0)
        mixer.setCrossfadeMilliseconds(0)
        let out = render(mixer, frames: 4000)
        XCTAssertEqual(out.left[3500], 0.45, accuracy: 0.005)
        XCTAssertEqual(out.right[3500], 0.225, accuracy: 0.005)
    }

    func testProcessedUnderrunFallsBackToOriginal() throws {
        let mixer = try makeMixer()
        pushConstant(mixer, frames: 2048, original: 0.3, vocal: 0.1, instrumental: 0.1)
        let first = render(mixer, frames: 1024)
        XCTAssertTrue(mixer.isProcessedAudioActive)
        XCTAssertTrue(first.left.contains { $0 != 0 })
        _ = render(mixer, frames: 1024)
        // No more frames in either ring: next callback reports an underrun and stays silent.
        let second = render(mixer, frames: 512)
        XCTAssertGreaterThan(mixer.underrunCount, 0)
        XCTAssertTrue(second.left.allSatisfy { $0 == 0 })
    }

    func testOutputNeverClips() throws {
        let mixer = try makeMixer()
        pushConstant(mixer, frames: 4096, original: 0.9, vocal: 0.8, instrumental: 0.8)
        mixer.setVocalGain(0.5)
        mixer.setCrossfadeMilliseconds(0)
        let out = render(mixer, frames: 3000)
        XCTAssertTrue(out.left.allSatisfy { $0 >= -1 && $0 <= 1 })
        XCTAssertTrue(out.right.allSatisfy { $0 >= -1 && $0 <= 1 })
    }

    func testDiagnosticsReportZeroPersistentStorage() {
        let diagnostics = AESingDiagnostics()
        diagnostics.recordInference(seconds: 0.25)
        diagnostics.recordProcessedAudio(seconds: 3)
        let snapshot = diagnostics.snapshot(underruns: 1)
        XCTAssertEqual(snapshot.persistentSeparatedAudioBytes, 0)
        XCTAssertEqual(snapshot.fullSongPreprocessingCount, 0)
        XCTAssertEqual(snapshot.inferenceCount, 1)
        XCTAssertEqual(snapshot.underruns, 1)
        XCTAssertNotNil(snapshot.realTimeFactor)
    }

    func testNativeSeparatorIsolatesCenterVocalAndKeepsSideInstrumental() throws {
        let engine = AESingInferenceEngine(model: .listenifyNative)
        try engine.prepare()
        let n = AESingModelDescriptor.listenifyNative.segmentSamples
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sampleRate)
            let vocal = 0.35 * sin(2 * Float.pi * 440 * t)
            let sideInstrument = 0.25 * sin(2 * Float.pi * 220 * t)
            left[i] = vocal + sideInstrument
            right[i] = vocal
        }
        let result = try engine.separateSegment(left: left, right: right)
        let start = 4_096
        let end = n - 4_096
        var vocalRms = 0.0, instLeftRms = 0.0, instRightRms = 0.0, sideRms = 0.0
        for i in start..<end {
            vocalRms += Double(result.vocalLeft[i] * result.vocalLeft[i])
            instLeftRms += Double(result.instrumentalLeft[i] * result.instrumentalLeft[i])
            instRightRms += Double(result.instrumentalRight[i] * result.instrumentalRight[i])
            let t = Float(i) / Float(sampleRate)
            let side = 0.25 * sin(2 * Float.pi * 220 * t)
            sideRms += Double(side * side)
        }
        let count = Double(end - start)
        vocalRms = (vocalRms / count).squareRoot()
        instLeftRms = (instLeftRms / count).squareRoot()
        instRightRms = (instRightRms / count).squareRoot()
        sideRms = (sideRms / count).squareRoot()
        // Centre vocal is extracted into the vocal stem.
        XCTAssertGreaterThan(vocalRms, 0.12)
        // Right channel holds only the centre vocal, so the instrumental right channel is near silent.
        XCTAssertLessThan(instRightRms, 0.06)
        // The side-only instrumental survives in the left channel.
        XCTAssertGreaterThan(instLeftRms, 0.12)
        XCTAssertGreaterThan(instLeftRms / sideRms, 0.45)
    }

    func testNativeSeparatorIsFasterThanRealTime() throws {
        let engine = AESingInferenceEngine(model: .listenifyNative)
        try engine.prepare()
        let model = AESingModelDescriptor.listenifyNative
        let n = model.segmentSamples
        let left = (0..<n).map { 0.3 * sin(2 * Float.pi * 440 * Float($0) / Float(sampleRate)) }
        let right = (0..<n).map { 0.25 * sin(2 * Float.pi * 660 * Float($0) / Float(sampleRate)) }
        let timed = try engine.timedSegment(left: left, right: right)
        let hopSeconds = Double(model.hopSamples) / sampleRate
        XCTAssertLessThan(timed.seconds, hopSeconds, "Native DSP must be faster than the playback window it produces")
    }

    @MainActor
    func testNativeEnginePreparesWithoutAnyModelFiles() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("listenify-native-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = AESingEngine(configuration: AESingEngineConfiguration(modelsDirectory: directory))
        let prepared = await engine.prepareModel()
        XCTAssertTrue(prepared)
        XCTAssertEqual(engine.state, .ready)
        XCTAssertTrue(engine.isPrepared)
        XCTAssertNil(engine.modelManager.packageURL())
        XCTAssertTrue(engine.modelManager.isModelAvailable())
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        let snapshot = engine.diagnosticsSnapshot()
        XCTAssertEqual(snapshot.engineState, .ready)
        XCTAssertEqual(snapshot.persistentSeparatedAudioBytes, 0)
    }

    @MainActor
    func testLegacyAdapterCannotActivateWhenPolicyDenies() async {
        var activations = 0
        let bridge = AESingLegacyBridge(
            activate: { _ in activations += 1; return true },
            deactivate: {},
            hasCachedStems: { _ in false }
        )
        let adapter = AESingLegacyAdapter(bridge: bridge, accessPolicy: { false })
        XCTAssertFalse(adapter.isAvailable)
        let started = await adapter.activate(videoId: "song")
        XCTAssertFalse(started)
        XCTAssertEqual(activations, 0)
        adapter.accessPolicy = { true }
        let allowed = await adapter.activate(videoId: "song")
        XCTAssertTrue(allowed)
        XCTAssertEqual(activations, 1)
    }

    func testQualityManagerAdaptsAutomaticProfile() {
        let quality = AESingQualityManager(profile: .automatic)
        quality.observe(realTimeFactor: 0.95, thermalPressure: .nominal)
        quality.observe(realTimeFactor: 0.95, thermalPressure: .nominal)
        XCTAssertEqual(quality.profile, .balanced)
        quality.observe(realTimeFactor: 0.1, thermalPressure: .critical)
        XCTAssertEqual(quality.profile, .efficient)
        quality.setProfile(.highQuality)
        quality.observe(realTimeFactor: 2.0, thermalPressure: .serious)
        XCTAssertEqual(quality.profile, .highQuality)
    }
}
