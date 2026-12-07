import XCTest
import Foundation
import AEFoundation
@testable import AEPlayback

#if canImport(AVFoundation) && os(macOS)
import AVFoundation

/// Exercises the real AVAudioEngine output graph in offline manual-rendering mode. This is the Apple
/// output path itself (source node → mixer → output), not a stand-in buffer.
final class RealtimeOutputTests: XCTestCase {
    func testManualRenderingDeliversEnqueuedAudio() throws {
        let output = try AERealtimeAudioOutput(sampleRate: 48_000, channelCount: 2, ringCapacity: 16_384)
        let frames = 2_048
        var left = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        for index in 0..<frames {
            let value = Float(sin(2 * Double.pi * 440 * Double(index) / 48_000)) * 0.25
            left[index] = value
            right[index] = value
        }
        XCTAssertEqual(output.enqueue(planar: [left, right]), frames)

        do {
            try output.startManualRendering(maximumFrameCount: 1_024)
            var rendered = 0
            var peak: Float = 0
            var nonZero = 0
            while rendered < frames {
                let block = try output.renderOffline(frames: 1_024)
                guard let channels = block.floatChannelData else {
                    XCTFail("Manual rendering returned no float channels")
                    break
                }
                XCTAssertEqual(Int(block.frameLength), 1_024)
                XCTAssertEqual(Int(block.format.channelCount), 2)
                for channel in 0..<2 {
                    for frame in 0..<Int(block.frameLength) {
                        let value = channels[channel][frame]
                        peak = max(peak, abs(value))
                        if value != 0 { nonZero += 1 }
                    }
                }
                rendered += Int(block.frameLength)
            }
            XCTAssertEqual(rendered, frames)
            XCTAssertGreaterThan(peak, 0.05, "The output path must deliver the enqueued signal")
            XCTAssertGreaterThan(nonZero, frames / 2, "Most frames must be non-silent")
        }

        output.stop()
        XCTAssertFalse(output.isRunning, "stop() must leave the engine stopped")
    }

    func testManualRenderingRejectsBlocksLargerThanItsMaximum() throws {
        let output = try AERealtimeAudioOutput(sampleRate: 48_000, channelCount: 2, ringCapacity: 4_096)
        try output.startManualRendering(maximumFrameCount: 256)
        defer { output.stop() }
        XCTAssertThrowsError(try output.renderOffline(frames: 512))
    }
}
#endif
