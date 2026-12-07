import Foundation
import XCTest
import CAEDSP

final class BiquadTests: XCTestCase {
    func testPeakingResponseMatchesDesign() throws {
        let fs = 48_000.0
        let cascade = try XCTUnwrap(ae_biquad_cascade_create(8))
        defer { ae_biquad_cascade_destroy(cascade) }
        XCTAssertEqual(ae_biquad_cascade_design(cascade, AE_FILTER_PEAKING, fs, 1_000, 6, 1.0, 0, 1), 1)

        let frames = 96_000
        let input = TestSignal.sine(frequency: 1_000, sampleRate: fs, frames: frames, amplitude: 0.1)
        var output = [Double](repeating: 0, count: frames)
        ae_biquad_cascade_process(cascade, input, &output, Int32(frames))

        let inputRMS = TestSignal.rms(input, from: frames / 2, to: frames)
        let outputRMS = TestSignal.rms(output, from: frames / 2, to: frames)
        let gain = 20 * log10(outputRMS / inputRMS)
        XCTAssertEqual(gain, 6.0, accuracy: 0.1)
    }

    func testButterworthIsMinusThreeDBAtCutoff() throws {
        let fs = 48_000.0
        let cascade = try XCTUnwrap(ae_biquad_cascade_create(8))
        defer { ae_biquad_cascade_destroy(cascade) }
        XCTAssertEqual(ae_biquad_cascade_design(cascade, AE_FILTER_LOW_PASS, fs, 1_000, 0, 0.707, 0, 4), 2)

        let frames = 144_000
        let input = TestSignal.sine(frequency: 1_000, sampleRate: fs, frames: frames, amplitude: 0.5)
        var output = [Double](repeating: 0, count: frames)
        ae_biquad_cascade_process(cascade, input, &output, Int32(frames))
        let inputRMS = TestSignal.rms(input, from: frames / 2, to: frames)
        let outputRMS = TestSignal.rms(output, from: frames / 2, to: frames)
        let gain = 20 * log10(outputRMS / inputRMS)
        XCTAssertEqual(gain, -3.01, accuracy: 0.15)
    }

    func testCascadeFrequencyResponseFunction() {
        var coeffs = ae_biquad_coeffs()
        XCTAssertEqual(ae_biquad_design(AE_FILTER_HIGH_SHELF, 48_000, 4_000, 4, 0.707, 12, &coeffs), 0)
        let high = ae_biquad_magnitude_db(&coeffs, 12_000, 48_000)
        XCTAssertGreaterThan(high, 3.0)
        let low = ae_biquad_magnitude_db(&coeffs, 100, 48_000)
        XCTAssertEqual(low, 0.0, accuracy: 0.1)
    }
}

final class LoudnessTests: XCTestCase {
    func testEBU3341SineMinus23() {
        let fs = 48_000.0
        let amplitude = pow(10.0, -23.0 / 20.0)
        let frames = Int(fs * 6)
        let signal = TestSignal.sine(frequency: 1_000, sampleRate: fs, frames: frames, amplitude: amplitude)
        var result = ae_loudness_result()
        let status = withPlanarPointers([signal, signal]) { pointers in
            withConstChannelPointer(pointers) { channels in
                ae_loudness_analyze(channels, 2, Int64(frames), fs, &result)
            }
        }
        XCTAssertEqual(status, 0)
        XCTAssertEqual(result.integrated_lufs, -23.0, accuracy: 0.15)
        XCTAssertTrue(result.integrated_lufs.isFinite)
    }

    func testLoudnessRangeAcrossLevels() {
        let fs = 48_000.0
        let loud = TestSignal.sine(frequency: 1_000, sampleRate: fs, frames: Int(fs * 5),
                                   amplitude: pow(10.0, -18.0 / 20.0))
        let quiet = TestSignal.sine(frequency: 1_000, sampleRate: fs, frames: Int(fs * 5),
                                    amplitude: pow(10.0, -38.0 / 20.0))
        let signal = loud + quiet
        var result = ae_loudness_result()
        let status = withPlanarPointers([signal, signal]) { pointers in
            withConstChannelPointer(pointers) { channels in
                ae_loudness_analyze(channels, 2, Int64(signal.count), fs, &result)
            }
        }
        XCTAssertEqual(status, 0)
        XCTAssertGreaterThan(result.loudness_range_lu, 5.0)
    }

    func testTruePeakDetectsInterSampleOvers() {
        let frames = 4_800
        let nyquist = (0..<frames).map { index in index % 2 == 0 ? 0.9 : -0.9 }
        let peak = withPlanarPointers([nyquist]) { pointers in
            withConstChannelPointer(pointers) { channels in
                ae_loudness_true_peak_db(channels, 1, Int64(frames))
            }
        }
        XCTAssertGreaterThan(peak, 20 * log10(0.9))
    }
}

final class LimiterTests: XCTestCase {
    func testTruePeakCeilingOnInterSampleBurst() throws {
        let fs = 48_000.0
        let limiter = try XCTUnwrap(ae_limiter_create(1, fs, -1, 3, 120))
        defer { ae_limiter_destroy(limiter) }
        XCTAssertEqual(ae_limiter_latency_samples(limiter), 144)

        let frames = 4_096
        var input = [Double](repeating: 0, count: frames)
        for index in 0..<frames {
            // +3 dB above full scale, with the worst-case inter-sample phase.
            input[index] = index % 2 == 0 ? 1.414 : -1.414
        }
        var output = [Double](repeating: 0, count: frames)
        withPlanarPointers([input]) { pointers in
            withConstChannelPointer(pointers) { channels in
                var mutable: [[Double]] = [[Double](repeating: 0, count: frames)]
                withMutablePlanarPointers(&mutable) { outputs in
                    withMutableChannelPointer(outputs) { outChannels in
                        ae_limiter_process(limiter, channels, outChannels, Int32(frames))
                    }
                }
                output = mutable[0]
            }
        }
        let ceiling = pow(10.0, -1.0 / 20.0)
        XCTAssertLessThanOrEqual(TestSignal.maximum(output), ceiling * 1.0001)
        XCTAssertTrue(output.allSatisfy { $0.isFinite })
    }

    func testLimiterPassthroughBelowCeiling() throws {
        let fs = 48_000.0
        let limiter = try XCTUnwrap(ae_limiter_create(1, fs, -1, 3, 120))
        defer { ae_limiter_destroy(limiter) }
        let frames = 2_048
        let input = TestSignal.sine(frequency: 440, sampleRate: fs, frames: frames, amplitude: 0.2)
        var output = [Double](repeating: 0, count: frames)
        withPlanarPointers([input]) { pointers in
            withConstChannelPointer(pointers) { channels in
                var mutable: [[Double]] = [[Double](repeating: 0, count: frames)]
                withMutablePlanarPointers(&mutable) { outputs in
                    withMutableChannelPointer(outputs) { outChannels in
                        ae_limiter_process(limiter, channels, outChannels, Int32(frames))
                    }
                }
                output = mutable[0]
            }
        }
        let latency = 144
        for index in latency..<frames {
            XCTAssertEqual(output[index], input[index - latency], accuracy: 1e-9)
        }
    }
}

final class ConvolverTests: XCTestCase {
    func testPartitionedConvolutionMatchesDirect() throws {
        let blockSize = 64
        let impulseLength = 200
        var impulse = [Double](repeating: 0, count: impulseLength)
        var state: UInt64 = 0x1234_5678_9ABC_DEF1
        for index in 0..<impulseLength {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            impulse[index] = Double(state >> 40) / Double(1 << 24) - 0.5
        }
        impulse[0] += 0.5

        let frames = 512
        var input = [Double](repeating: 0, count: frames)
        state = 0xDEAD_BEEF_CAFE_1234
        for index in 0..<frames {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            input[index] = Double(state >> 40) / Double(1 << 24) - 0.5
        }

        let convolver = try XCTUnwrap(ae_convolver_create(impulse, Int32(impulseLength), Int32(blockSize)))
        defer { ae_convolver_destroy(convolver) }
        XCTAssertEqual(ae_convolver_block_size(convolver), Int32(blockSize))
        XCTAssertEqual(ae_convolver_latency(convolver), 0)

        var output = [Double](repeating: 0, count: frames)
        var offset = 0
        while offset + blockSize <= frames {
            input.withUnsafeBufferPointer { inputBuffer in
                output.withUnsafeMutableBufferPointer { outputBuffer in
                    ae_convolver_process(
                        convolver,
                        inputBuffer.baseAddress! + offset,
                        outputBuffer.baseAddress! + offset,
                        Int32(blockSize)
                    )
                }
            }
            offset += blockSize
        }

        var direct = [Double](repeating: 0, count: frames)
        for n in 0..<frames {
            var sum = 0.0
            for k in 0..<impulseLength where k <= n {
                sum += impulse[k] * input[n - k]
            }
            direct[n] = sum
        }
        var maximumError = 0.0
        for index in 0..<frames {
            maximumError = max(maximumError, abs(output[index] - direct[index]))
        }
        XCTAssertLessThan(maximumError, 1e-9)
    }
}

final class ResamplerTests: XCTestCase {
    func testFrequencyPreservedAcrossResampling() throws {
        let inputRate = 48_000.0
        let outputRate = 44_100.0
        let resampler = try XCTUnwrap(ae_resampler_create(inputRate, outputRate, 1, 32))
        defer { ae_resampler_destroy(resampler) }
        let frames = Int(inputRate * 2)
        let input = TestSignal.sine(frequency: 1_000, sampleRate: inputRate, frames: frames, amplitude: 0.5)
        var output = [Double](repeating: 0, count: 120_000)
        let produced = withPlanarPointers([input]) { pointers in
            withConstChannelPointer(pointers) { channels in
                var mutable = [[Double]]([output])
                let count = withMutablePlanarPointers(&mutable) { outputs in
                    withMutableChannelPointer(outputs) { outChannels in
                        ae_resampler_process(resampler, channels, Int32(frames), outChannels, Int32(120_000))
                    }
                }
                output = mutable[0]
                return count
            }
        }
        XCTAssertGreaterThan(Int(produced), 80_000)
        let frequency = TestSignal.zeroCrossingFrequency(
            output, from: 4_000, to: Int(produced) - 4_000, sampleRate: outputRate)
        XCTAssertEqual(frequency, 1_000, accuracy: 25)
        XCTAssertGreaterThan(TestSignal.rms(output, from: 4_000, to: Int(produced) - 4_000), 0.3)
    }

    func testOversamplerProducesFactorSamples() throws {
        let oversampler = try XCTUnwrap(ae_oversampler_create(4))
        defer { ae_oversampler_destroy(oversampler) }
        XCTAssertEqual(ae_oversampler_factor(oversampler), 4)
        let input = [Double](repeating: 0.5, count: 64)
        var output = [Double](repeating: 0, count: 64 * 4)
        ae_oversampler_process(oversampler, input, &output, 64)
        XCTAssertTrue(output.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(TestSignal.maximum(output), 0.1)
    }
}

final class GraphTests: XCTestCase {
    func testPDCAlignsDryAndLimitedPaths() throws {
        let graph = try XCTUnwrap(ae_graph_create(1, 48_000, 256))
        defer { ae_graph_destroy(graph) }
        let dry = ae_graph_add_node(graph, AE_NODE_GAIN, "dry")
        XCTAssertEqual(dry, 0)
        let limited = ae_graph_add_node(graph, AE_NODE_LIMITER, "limiter")
        XCTAssertEqual(limited, 1)
        ae_graph_set_gain(graph, dry, 0)
        ae_graph_set_limiter(graph, limited, -1, 3, 120)
        XCTAssertEqual(ae_graph_connect(graph, AE_GRAPH_INPUT, dry), 0)
        XCTAssertEqual(ae_graph_connect(graph, dry, AE_GRAPH_OUTPUT), 0)
        XCTAssertEqual(ae_graph_connect(graph, AE_GRAPH_INPUT, limited), 0)
        XCTAssertEqual(ae_graph_connect(graph, limited, AE_GRAPH_OUTPUT), 0)
        XCTAssertEqual(ae_graph_compile(graph), 0)
        XCTAssertEqual(ae_graph_latency(graph), 144)

        var input = [Double](repeating: 0, count: 256)
        input[0] = 0.5
        var output: [[Double]] = [[Double](repeating: 0, count: 256)]
        withPlanarPointers([input]) { pointers in
            withConstChannelPointer(pointers) { inChannels in
                withMutablePlanarPointers(&output) { outPointers in
                    withMutableChannelPointer(outPointers) { outChannels in
                        ae_graph_process(graph, inChannels, outChannels, 256)
                    }
                }
            }
        }
        XCTAssertEqual(output[0][144], 1.0, accuracy: 0.05)
        var energyBefore = 0.0
        for index in 0..<140 { energyBefore += abs(output[0][index]) }
        XCTAssertLessThan(energyBefore, 0.01)
        var energyAfter = 0.0
        for index in 146..<256 { energyAfter += abs(output[0][index]) }
        XCTAssertLessThan(energyAfter, 0.01)
    }

    func testGainNodeHasZeroLatency() throws {
        let graph = try XCTUnwrap(ae_graph_create(2, 48_000, 128))
        defer { ae_graph_destroy(graph) }
        let gain = ae_graph_add_node(graph, AE_NODE_GAIN, "gain")
        ae_graph_set_gain(graph, gain, -6)
        ae_graph_connect(graph, AE_GRAPH_INPUT, gain)
        ae_graph_connect(graph, gain, AE_GRAPH_OUTPUT)
        XCTAssertEqual(ae_graph_compile(graph), 0)
        XCTAssertEqual(ae_graph_latency(graph), 0)
        XCTAssertEqual(ae_graph_node_count(graph), 1)
    }
}

final class SpatialTests: XCTestCase {
    func testHOAEncodeNormalizationAndRotationEnergy() throws {
        let order: Int32 = 3
        XCTAssertEqual(ae_hoa_channel_count(order), 16)
        let rotator = try XCTUnwrap(ae_hoa_rotator_create(order))
        defer { ae_hoa_rotator_destroy(rotator) }

        var coefficients = [Double](repeating: 0, count: 16)
        var state: UInt64 = 0xABCD_EF01_2345_6789
        for index in 0..<16 {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            coefficients[index] = Double(state >> 40) / Double(1 << 24) - 0.5
        }
        var rotated = [Double](repeating: 0, count: 16)
        ae_hoa_rotate(rotator, 37, 12, -20, coefficients, &rotated)

        let originalEnergy = coefficients.reduce(0) { $0 + $1 * $1 }
        let rotatedEnergy = rotated.reduce(0) { $0 + $1 * $1 }
        XCTAssertEqual(rotatedEnergy, originalEnergy, accuracy: originalEnergy * 0.02)
    }

    func testAllRADDecodingPeaksTowardSourceDirection() throws {
        let azimuths: [Double] = [0, 45, 90, 135, 180, -135, -90, -45]
        let elevations = [Double](repeating: 0, count: 8)
        let decoder = try XCTUnwrap(azimuths.withUnsafeBufferPointer { azimuthBuffer in
            elevations.withUnsafeBufferPointer { elevationBuffer in
                ae_allrad_decoder_create(1, azimuthBuffer.baseAddress, elevationBuffer.baseAddress, 8)
            }
        })
        defer { ae_allrad_decoder_destroy(decoder) }
        var coefficients = [Double](repeating: 0, count: 4)
        ae_hoa_encode(1, 45, 0, 0, &coefficients)
        var speakers = [Double](repeating: 0, count: 8)
        ae_allrad_decode(decoder, coefficients, &speakers)
        let maximumIndex = speakers.enumerated().max { abs($0.element) < abs($1.element) }?.offset
        XCTAssertEqual(maximumIndex, 1)
    }

    func testFDNRemainsStableAndBounded() throws {
        let reverb = try XCTUnwrap(ae_fdn_reverb_create(48_000, 1.5, 2.0, 1.0, 1.0, 0.4))
        defer { ae_fdn_reverb_destroy(reverb) }
        let block = 1_024
        var leftIn = [Double](repeating: 0, count: block)
        leftIn[0] = 1.0
        var rightIn = leftIn
        var leftOut = [Double](repeating: 0, count: block)
        var rightOut = [Double](repeating: 0, count: block)
        var peak = 0.0
        // 20 seconds of continuous processing: covers hundreds of feedback round trips.
        for _ in 0..<940 {
            leftOut = [Double](repeating: 0, count: block)
            rightOut = [Double](repeating: 0, count: block)
            ae_fdn_reverb_process(reverb, leftIn, rightIn, &leftOut, &rightOut, Int32(block))
            XCTAssertTrue(leftOut.allSatisfy { $0.isFinite })
            XCTAssertTrue(rightOut.allSatisfy { $0.isFinite })
            peak = max(peak, TestSignal.maximum(leftOut), TestSignal.maximum(rightOut))
            leftIn = [Double](repeating: 0, count: block)
            rightIn = [Double](repeating: 0, count: block)
        }
        XCTAssertLessThan(peak, 4.0)
    }

    func testImageSourceProducesPlausibleReflections() throws {
        let model = try XCTUnwrap(ae_image_source_create(10, 12, 4, 2))
        defer { ae_image_source_destroy(model) }
        var reflections = [ae_early_reflection](
            repeating: ae_early_reflection(delay_seconds: 0, azimuth_deg: 0, elevation_deg: 0, gain: 0, reflection_order: 0),
            count: 128
        )
        let count = Int(ae_image_source_generate(model, 2, 5, 1.5, 7, 5, 1.5, 0.8, &reflections, 128))
        XCTAssertGreaterThan(count, 3)
        for index in 1..<count {
                XCTAssertGreaterThanOrEqual(reflections[index].delay_seconds, reflections[index - 1].delay_seconds)
        }
        XCTAssertGreaterThan(reflections[0].delay_seconds, 0.0)
    }
}

final class TimePitchTests: XCTestCase {
    func testPitchShiftOctaveUp() throws {
        let fs = 48_000.0
        let frames = Int(fs * 2)
        let input = [TestSignal.sine(frequency: 440, sampleRate: fs, frames: frames, amplitude: 0.5)]
        let engine = try XCTUnwrap(ae_time_pitch_create(fs, 1))
        defer { ae_time_pitch_destroy(engine) }
        ae_time_pitch_set_semitones(engine, 12)
        let accepted = withPlanarPointers(input) { pointers in
            withConstChannelPointer(pointers) { channels in
                ae_time_pitch_process(engine, channels, Int32(frames), nil, 0)
            }
        }
        XCTAssertEqual(accepted, Int32(frames))

        var output: [[Double]] = [[Double](repeating: 0, count: 160_000)]
        let produced = withMutablePlanarPointers(&output) { pointers in
            withMutableChannelPointer(pointers) { channels in
                ae_time_pitch_flush(engine, channels, 160_000)
            }
        }
        XCTAssertGreaterThan(Int(produced), 80_000)
        let frequency = TestSignal.zeroCrossingFrequency(
            output[0], from: 4_000, to: Int(produced) - 4_000, sampleRate: fs)
        XCTAssertGreaterThan(frequency, 800)
        XCTAssertLessThan(frequency, 960)
    }

    func testSpeedDoublesDurationCompression() throws {
        let fs = 48_000.0
        let frames = Int(fs * 2)
        let input = [TestSignal.sine(frequency: 220, sampleRate: fs, frames: frames, amplitude: 0.4)]
        let engine = try XCTUnwrap(ae_time_pitch_create(fs, 1))
        defer { ae_time_pitch_destroy(engine) }
        ae_time_pitch_set_speed(engine, 2)
        withPlanarPointers(input) { pointers in
            withConstChannelPointer(pointers) { channels in
                _ = ae_time_pitch_process(engine, channels, Int32(frames), nil, 0)
            }
        }
        var output: [[Double]] = [[Double](repeating: 0, count: 100_000)]
        let produced = withMutablePlanarPointers(&output) { pointers in
            withMutableChannelPointer(pointers) { channels in
                ae_time_pitch_flush(engine, channels, 100_000)
            }
        }
        XCTAssertGreaterThan(Int(produced), 36_000)
        XCTAssertLessThan(Int(produced), 60_000)
        XCTAssertTrue(output[0].allSatisfy { $0.isFinite })
    }
}

final class PsychoacousticTests: XCTestCase {
    func testISO226ReferenceIsFlatAtOneKilohertz() {
        XCTAssertEqual(ae_iso226_compensation_db(1_000, 40), 0.0, accuracy: 1e-9)
        let bass = ae_iso226_compensation_db(40, 40)
        let loudBass = ae_iso226_compensation_db(40, 80)
        XCTAssertGreaterThan(bass, 0.0)
        XCTAssertLessThan(loudBass, bass)
    }

    func testCrossfeedZeroAmountIsBitExact() throws {
        let crossfeed = try XCTUnwrap(ae_crossfeed_create(48_000, 0, 250, 700))
        defer { ae_crossfeed_destroy(crossfeed) }
        let frames = 256
        let left = TestSignal.sine(frequency: 500, sampleRate: 48_000, frames: frames, amplitude: 0.7)
        let right = [Double](repeating: 0, count: frames)
        var outLeft = [Double](repeating: 0, count: frames)
        var outRight = [Double](repeating: 0, count: frames)
        ae_crossfeed_process(crossfeed, left, right, &outLeft, &outRight, Int32(frames))
        XCTAssertEqual(outLeft, left)
        XCTAssertEqual(outRight, right)
    }

    func testCrossfeedBleedsAcrossChannels() throws {
        let crossfeed = try XCTUnwrap(ae_crossfeed_create(48_000, 0.6, 250, 700))
        defer { ae_crossfeed_destroy(crossfeed) }
        let frames = 4_800
        let left = TestSignal.sine(frequency: 500, sampleRate: 48_000, frames: frames, amplitude: 0.7)
        let right = [Double](repeating: 0, count: frames)
        var outLeft = [Double](repeating: 0, count: frames)
        var outRight = [Double](repeating: 0, count: frames)
        ae_crossfeed_process(crossfeed, left, right, &outLeft, &outRight, Int32(frames))
        XCTAssertGreaterThan(TestSignal.rms(outRight, from: 1_000, to: frames), 0.0001)
        XCTAssertLessThan(TestSignal.rms(outRight, from: 1_000, to: frames),
                          TestSignal.rms(outLeft, from: 1_000, to: frames))
    }
}
