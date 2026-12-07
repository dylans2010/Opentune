import XCTest
import Foundation
import AEFoundation
 import AESpatial

/// The room engine must report a decay measured from the impulse response it actually renders,
/// not the preset table that was used to tune the feedback matrix.
final class RT60MeasurementTests: XCTestCase {
    func testMeasuredDecayTracksTheRenderedTail() throws {
        let engine = AERoomAcousticsEngine()
        for room in [AERoomPreset.studio, .intimate, .theater, .concert] {
            let measurement = try engine.measureRT60(room: room, sampleRate: 48_000)
            XCTAssertEqual(measurement.method, "Schroeder T30 (rendered IR)", "\(room) must be measured")
            let design = room.rt60
            XCTAssertEqual(measurement.midSeconds, design.mid, accuracy: design.mid * 0.45)
            XCTAssertEqual(measurement.lowSeconds, design.low, accuracy: design.low * 0.5)
            XCTAssertEqual(measurement.highSeconds, design.high, accuracy: design.high * 0.55)
            XCTAssertGreaterThan(measurement.midSeconds, 0.05)
        }
    }

    func testDecayEstimatorRejectsSilenceAndTracksKnownTimeConstant() {
        XCTAssertNil(AERoomAcousticsEngine.decaySeconds(samples: [Float](repeating: 0, count: 4_096), sampleRate: 48_000))

        // A synthetic exponential decay with RT60 = 1.0 s, sampled at 48 kHz.
        let sampleRate = 48_000.0
        let samples = (0..<48_000).map { index -> Float in
            Float(exp(-6.907_755 * Double(index) / sampleRate))
        }
        let measured = AERoomAcousticsEngine.decaySeconds(samples: samples, sampleRate: sampleRate)
        XCTAssertNotNil(measured)
        XCTAssertEqual(measured ?? 0, 1.0, accuracy: 0.08)
    }

    func testOriginalBypassHasNoMeasurement() {
        let engine = AERoomAcousticsEngine()
        XCTAssertThrowsError(try engine.measureRT60(room: .original))
    }
}
