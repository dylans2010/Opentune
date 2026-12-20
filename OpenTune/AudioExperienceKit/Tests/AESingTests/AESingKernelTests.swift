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
