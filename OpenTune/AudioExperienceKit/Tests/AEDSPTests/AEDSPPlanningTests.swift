import CAEDSP
import XCTest
@testable import AEDSP
import AEFoundation

final class AEDSPGraphValidationTests: XCTestCase {

    private func node(_ id: Int, _ kind: AENodeKind, channels: Int = 2) -> AENodeDescriptor {
        AENodeDescriptor(id: id, name: "\(kind)", kind: kind, inputChannelCount: channels, outputChannelCount: channels)
    }

    func testRejectsCycles() {
        let description = AERenderGraphDescription(
            sampleRate: 48_000,
            nodes: [node(1, .gain), node(2, .gain)],
            edges: [
                AEGraphEdge(from: .input, to: .node(1)),
                AEGraphEdge(from: .node(1), to: .node(2)),
                AEGraphEdge(from: .node(2), to: .node(1)),
                AEGraphEdge(from: .node(2), to: .output),
            ]
        )
        XCTAssertThrowsError(try description.validated()) { error in
            XCTAssertTrue("\(error)".contains("cycle"))
        }
    }

    func testRejectsChannelMismatch() {
        let description = AERenderGraphDescription(
            sampleRate: 48_000,
            nodes: [node(1, .gain, channels: 1)],
            edges: [
                AEGraphEdge(from: .input, to: .node(1)),
                AEGraphEdge(from: .node(1), to: .output),
            ]
        )
        XCTAssertThrowsError(try description.validated()) { error in
            XCTAssertTrue("\(error)".contains("Channel mismatch"))
        }
    }

    func testRejectsUnknownNode() {
        let description = AERenderGraphDescription(
            sampleRate: 48_000,
            nodes: [node(1, .gain)],
            edges: [
                AEGraphEdge(from: .input, to: .node(1)),
                AEGraphEdge(from: .node(1), to: .node(9)),
                AEGraphEdge(from: .node(1), to: .output),
            ]
        )
        XCTAssertThrowsError(try description.validated())
    }

    func testRejectsResamplerInsideGraph() {
        let resampler = AENodeDescriptor(
            id: 1,
            name: "SRC",
            kind: .resampler,
            resampleInputRate: 44_100,
            resampleOutputRate: 48_000
        )
        let description = AERenderGraphDescription.linearChain(sampleRate: 44_100, nodes: [resampler])
        XCTAssertThrowsError(try AERenderGraphCompiler.compile(description)) { error in
            XCTAssertTrue("\(error)".contains("resampler"))
        }
    }

    func testLinearChainTopology() throws {
        let description = AERenderGraphDescription.linearChain(
            sampleRate: 48_000,
            nodes: [node(1, .gain), node(2, .biquadCascade)]
        )
        XCTAssertEqual(try description.topologicalOrder(), [1, 2])
    }
}

final class AEDSPPDCTests: XCTestCase {

    func testPDCAlignsLimiterAndDryBranches() throws {
        let limiter = AENodeDescriptor(
            id: 2,
            name: "Limiter",
            kind: .limiter,
            limiter: AELimiterConfiguration(ceilingDBTP: -1, lookaheadMilliseconds: 3, releaseMilliseconds: 100)
        )
        let merger = AENodeDescriptor(id: 3, name: "Merge", kind: .merger)
        let description = AERenderGraphDescription(
            sampleRate: 48_000,
            maximumBlockFrames: 256,
            nodes: [AENodeDescriptor(id: 1, name: "Gain", kind: .gain), limiter, merger],
            edges: [
                AEGraphEdge(from: .input, to: .node(1)),
                AEGraphEdge(from: .input, to: .node(2)),
                AEGraphEdge(from: .node(1), to: .node(3)),
                AEGraphEdge(from: .node(2), to: .node(3)),
                AEGraphEdge(from: .node(3), to: .output),
            ]
        )
        let plan = try PDCSolver.solve(description)
        let expected = Int((3.0 / 1_000 * 48_000).rounded())

        XCTAssertEqual(plan.totalLatency, expected)
        let gainEdge = AEGraphEdge(from: .node(1), to: .node(3))
        XCTAssertEqual(plan.edgeDelays[gainEdge], expected)
        let limiterEdge = AEGraphEdge(from: .node(2), to: .node(3))
        XCTAssertEqual(plan.edgeDelays[limiterEdge], 0)
    }

    func testPDCImpulseArrivesAligned() throws {
        let limiter = AENodeDescriptor(
            id: 2,
            name: "Limiter",
            kind: .limiter,
            limiter: AELimiterConfiguration(ceilingDBTP: 0, lookaheadMilliseconds: 3, releaseMilliseconds: 100)
        )
        let merger = AENodeDescriptor(id: 3, name: "Merge", kind: .merger)
        let description = AERenderGraphDescription(
            sampleRate: 48_000,
            maximumBlockFrames: 256,
            nodes: [AENodeDescriptor(id: 1, name: "Gain", kind: .gain), limiter, merger],
            edges: [
                AEGraphEdge(from: .input, to: .node(1)),
                AEGraphEdge(from: .input, to: .node(2)),
                AEGraphEdge(from: .node(1), to: .node(3)),
                AEGraphEdge(from: .node(2), to: .node(3)),
                AEGraphEdge(from: .node(3), to: .output),
            ]
        )
        let format = AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .stereo)
        var input = AEFloatPCM(format: format, channels: [[Float]](repeating: [Float](repeating: 0, count: 512), count: 2))
        input.channels[0][0] = 1
        input.channels[1][0] = 1

        let renderer = AEDeterministicOfflineRenderer(description: description, compensateLatency: true)
        let output = try renderer.render(input)
        let left = output.channels[0].map(Double.init)
        XCTAssertEqual(left.count, 512)

        let peakIndex = left.enumerated().max(by: { abs($0.element) < abs($1.element) })?.offset
        XCTAssertEqual(peakIndex, 0, "PDC must align both branches at the first sample")
        XCTAssertGreaterThan(left[0], 1.5, "Both branches must contribute at the same sample")
    }
}

final class AEDSPGraphExecutionTests: XCTestCase {

    private func makeInput(frames: Int = 512, channels: Int = 2) -> AEFloatPCM {
        let format = AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .stereo)
        var channelsData: [[Float]] = []
        for channel in 0..<channels {
            channelsData.append((0..<frames).map { index in
                Float(sin(2 * Double.pi * 440 * Double(index) / 48_000) * 0.4 + Double(channel) * 0.01)
            })
        }
        return AEFloatPCM(format: format, channels: channelsData)
    }

    func testUnityGainIsBitExact() throws {
        let node = AENodeDescriptor(id: 1, name: "Unity", kind: .gain, gainDB: 0)
        let description = AERenderGraphDescription.linearChain(sampleRate: 48_000, nodes: [node])
        let input = makeInput()
        let output = try AEDeterministicOfflineRenderer(description: description).render(input)
        XCTAssertEqual(output.channels, input.channels)
    }

    func testBypassedNodeIsBitExact() throws {
        let node = AENodeDescriptor(
            id: 1,
            name: "Bypassed EQ",
            kind: .biquadCascade,
            isBypassed: true,
            eqBands: [AEEQBand(type: .peaking, frequency: 1_000, gainDB: 12, q: 1)]
        )
        let description = AERenderGraphDescription.linearChain(sampleRate: 48_000, nodes: [node])
        let input = makeInput()
        let output = try AEDeterministicOfflineRenderer(description: description).render(input)
        XCTAssertEqual(output.channels, input.channels)
    }

    func testEQBoostChangesSignal() throws {
        let node = AENodeDescriptor(
            id: 1,
            name: "EQ",
            kind: .biquadCascade,
            eqBands: [AEEQBand(type: .peaking, frequency: 440, gainDB: 12, q: 1)]
        )
        let description = AERenderGraphDescription.linearChain(sampleRate: 48_000, nodes: [node])
        let input = makeInput(frames: 8_192)
        let output = try AEDeterministicOfflineRenderer(description: description).render(input)
        let inputRMS = rms(input.channels[0].map(Double.init), from: 2_000, to: 8_000)
        let outputRMS = rms(output.channels[0].map(Double.init), from: 2_000, to: 8_000)
        XCTAssertGreaterThan(outputRMS / max(inputRMS, 1e-9), 2.5)
    }

    func testOfflineRendererIsDeterministic() throws {
        let node = AENodeDescriptor(
            id: 1,
            name: "EQ",
            kind: .biquadCascade,
            eqBands: [AEEQBand(type: .lowShelf, frequency: 120, gainDB: 4, q: 0.7)]
        )
        let description = AERenderGraphDescription.linearChain(sampleRate: 48_000, nodes: [node])
        let renderer = AEDeterministicOfflineRenderer(description: description)
        let input = makeInput(frames: 2_000)
        let first = try renderer.render(input)
        let second = try renderer.render(input)
        XCTAssertEqual(first.channels, second.channels)
    }

    func testStemMixerSoloAndGain() throws {
        let node = AENodeDescriptor(
            id: 1,
            name: "Stems",
            kind: .stemMixer,
            inputChannelCount: 4,
            outputChannelCount: 2,
            stems: [
                AEStemMix(id: "vocal", name: "Vocal", gainDB: 0, pan: -1, isSoloed: true),
                AEStemMix(id: "drums", name: "Drums", gainDB: 0, pan: 1),
            ]
        )
        let description = AERenderGraphDescription(
            sampleRate: 48_000,
            inputChannelCount: 4,
            outputChannelCount: 2,
            nodes: [node],
            edges: [
                AEGraphEdge(from: .input, to: .node(1)),
                AEGraphEdge(from: .node(1), to: .output),
            ]
        )
        let format = AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .discrete(count: 4))
        var channels = [[Float]](repeating: [Float](repeating: 0, count: 256), count: 4)
        for index in 0..<256 {
            channels[0][index] = 0.5  // vocal L
            channels[1][index] = 0.5  // vocal R
            channels[2][index] = 0.5  // drums L (muted by solo)
            channels[3][index] = 0.5  // drums R
        }
        let input = AEFloatPCM(format: format, channels: channels)
        let output = try AEDeterministicOfflineRenderer(description: description).render(input)
        // Vocal hard-left: left keeps its level, right is silent; drums are excluded by solo.
        XCTAssertEqual(output.channels[0][100], 0.5, accuracy: 1e-4)
        XCTAssertEqual(output.channels[1][100], 0, accuracy: 1e-4)
    }

    func testDitherChangesLowBitAndPreservesSilence() throws {
        let node = AENodeDescriptor(
            id: 1,
            name: "Dither",
            kind: .dither,
            ditherBits: 16,
            ditherMode: .tpdf
        )
        let description = AERenderGraphDescription.linearChain(sampleRate: 48_000, nodes: [node])
        let format = AEAudioFormat(sampleRate: 48_000, sampleFormat: .float32, channelLayout: .stereo)
        let input = AEFloatPCM(
            format: format,
            channels: [[Float](repeating: 0.25, count: 256), [Float](repeating: 0.25, count: 256)]
        )
        let output = try AEDeterministicOfflineRenderer(description: description).render(input)
        XCTAssertNotEqual(output.channels[0], input.channels[0])
        XCTAssertLessThan(abs(Double(output.channels[0][50] - 0.25)), 0.001)
    }
}

// MARK: - EQ design

final class AEDSPEQTests: XCTestCase {

    func testResponseMatchesKernelMagnitude() throws {
        let bands = [
            AEEQBand(type: .peaking, frequency: 1_000, gainDB: -6, q: 1.4),
            AEEQBand(type: .lowShelf, frequency: 120, gainDB: 4, q: 0.7),
            AEEQBand(type: .highShelf, frequency: 8_000, gainDB: -3, q: 0.7),
            AEEQBand(type: .highPass, frequency: 40, slopeDBPerOctave: 24),
        ]
        let designer = ParametricEQDesigner(sampleRate: 48_000, bands: bands)
        let sections = try designer.allSections()
        var expected = [Double](repeating: 0, count: sections.count)
        for (index, section) in sections.enumerated() {
            var coefficients = section.kernelValue
            expected[index] = ae_biquad_magnitude_db(&coefficients, 1_000, 48_000)
            XCTAssertEqual(section.magnitudeDB(at: 1_000, sampleRate: 48_000), expected[index], accuracy: 1e-9)
        }
        let totalExpected = expected.reduce(0, +)
        XCTAssertEqual(designer.magnitudeDB(at: 1_000), totalExpected, accuracy: 1e-9)

        for frequency in [50.0, 120.0, 440.0, 1_000.0, 4_000.0, 12_000.0] {
            let design = designer.magnitudeDB(at: frequency)
            let reference = sections.reduce(0.0) { partial, section in
                partial + section.magnitudeDB(at: frequency, sampleRate: 48_000)
            }
            XCTAssertEqual(design, reference, accuracy: 1e-9)
        }
    }

    func testPreampHeadroomIsNonPositive() {
        let bands = [
            AEEQBand(type: .peaking, frequency: 100, gainDB: 6, q: 1),
            AEEQBand(type: .peaking, frequency: 1_000, gainDB: 3, q: 1),
        ]
        let designer = ParametricEQDesigner(sampleRate: 48_000, bands: bands)
        XCTAssertLessThanOrEqual(designer.preampHeadroomDB(), 0)
        XCTAssertLessThan(designer.preampHeadroomDB(), -5)
    }

    func testLinearPhaseFIRIsSymmetricAndMatchesTarget() {
        let bands = [AEEQBand(type: .peaking, frequency: 1_000, gainDB: 6, q: 1)]
        let target = ParametricEQDesigner(sampleRate: 48_000, bands: bands)
        let fir = LinearPhaseFIRDesigner.design(bands: bands, sampleRate: 48_000, taps: 1_023)
        XCTAssertTrue(fir.isSymmetric)
        XCTAssertEqual(fir.taps, 1_023)
        XCTAssertEqual(fir.latencyFrames, 511)
        XCTAssertEqual(fir.magnitudeDB(at: 1_000), target.magnitudeDB(at: 1_000), accuracy: 1.0)
        XCTAssertEqual(fir.magnitudeDB(at: 200), target.magnitudeDB(at: 200), accuracy: 1.0)
    }

    func testLinearPhaseFIRFlatTargetIsNearIdentity() {
        let fir = LinearPhaseFIRDesigner.design(bands: [], sampleRate: 48_000, taps: 511)
        XCTAssertTrue(fir.isSymmetric)
        XCTAssertEqual(fir.magnitudeDB(at: 1_000), 0, accuracy: 0.05)
        XCTAssertEqual(fir.magnitudeDB(at: 10_000), 0, accuracy: 0.1)
    }
}

// MARK: - AutoEQ

final class AutoEQParserTests: XCTestCase {

    func testParsesRealisticProfile() throws {
        let text = """
        # Harman-style example
        Preamp: -6.2 dB
        Filter 1: ON PK Fc 105 Hz Gain -1.9 dB Q 0.70
        Filter 2: ON LSC Fc 60 Hz Gain 2.0 dB Q 0.70
        Filter 3: ON HSC Fc 10000 Hz Gain -3.5 dB Q 0.70
        Filter 4: OFF PK Fc 3000 Hz Gain 1.0 dB Q 1.20
        """
        let profile = try AutoEQParser.parse(text)
        XCTAssertEqual(profile.preampDB, -6.2, accuracy: 1e-9)
        XCTAssertEqual(profile.bands.count, 4)
        XCTAssertEqual(profile.bands[0].type, .peaking)
        XCTAssertEqual(profile.bands[0].frequency, 105, accuracy: 1e-9)
        XCTAssertEqual(profile.bands[1].type, .lowShelf)
        XCTAssertEqual(profile.bands[2].type, .highShelf)
        XCTAssertFalse(profile.bands[3].isEnabled)
        XCTAssertEqual(profile.compensatedBands[0].gainDB, -8.1, accuracy: 1e-9)
    }

    func testRejectsMissingFrequency() {
        XCTAssertThrowsError(try AutoEQParser.parse("Filter 1: ON PK Gain -2 dB Q 1.0"))
    }

    func testRejectsUnknownType() {
        XCTAssertThrowsError(try AutoEQParser.parse("Filter 1: ON XYZ Fc 1000 Hz Gain 0 dB Q 1.0"))
    }

    func testRejectsDuplicateIndex() {
        let text = """
        Filter 1: ON PK Fc 1000 Hz Gain 0 dB Q 1.0
        Filter 1: ON PK Fc 2000 Hz Gain 0 dB Q 1.0
        """
        XCTAssertThrowsError(try AutoEQParser.parse(text))
    }

    func testRejectsEmptyProfile() {
        XCTAssertThrowsError(try AutoEQParser.parse("# only comments\n"))
    }
}

// MARK: - Loudness

final class LoudnessGainPlannerTests: XCTestCase {

    func testPeakCeilingLimitsGain() {
        let plan = LoudnessGainPlanner.trackGain(
            trackLUFS: -20,
            truePeakDBTP: -0.5,
            target: AELoudnessTarget(targetLUFS: -14, ceilingDBTP: -1)
        )
        XCTAssertEqual(plan.gainDB, -0.5, accuracy: 1e-9)
        XCTAssertTrue(plan.isPeakLimited)
        XCTAssertEqual(plan.resultingTruePeakDBTP, -1.0, accuracy: 1e-9)
        XCTAssertEqual(plan.resultingLUFS, -20.5, accuracy: 1e-9)
    }

    func testLoudnessTargetAppliesWhenHeadroomAllows() {
        let plan = LoudnessGainPlanner.trackGain(
            trackLUFS: -20,
            truePeakDBTP: -12,
            target: AELoudnessTarget(targetLUFS: -14, ceilingDBTP: -1)
        )
        XCTAssertEqual(plan.gainDB, 6, accuracy: 1e-9)
        XCTAssertFalse(plan.isPeakLimited)
        XCTAssertLessThanOrEqual(plan.resultingTruePeakDBTP, -1 + 1e-9)
    }

    func testAlbumModePreservesRelativeLoudness() {
        let target = AELoudnessTarget(targetLUFS: -14, ceilingDBTP: -1)
        let plans = LoudnessGainPlanner.albumPlan(
            tracks: [(-22, -12.0), (-16, -12.0), (-28, -12.0)],
            target: target
        )
        XCTAssertEqual(plans.count, 3)
        let albumLUFS = (-22.0 - 16.0 - 28.0) / 3
        let expectedGain = target.targetLUFS - albumLUFS
        for (index, plan) in plans.enumerated() {
            XCTAssertEqual(plan.gainDB, expectedGain, accuracy: 1e-9)
            XCTAssertEqual(plan.resultingLUFS, [-22.0, -16.0, -28.0][index] + expectedGain, accuracy: 1e-9)
        }
        XCTAssertEqual(plans[0].resultingLUFS - plans[1].resultingLUFS, -6, accuracy: 1e-9)
    }

    func testGainRampIsMonotonicAndBounded() {
        let ramp = LoudnessGainPlanner.gainRamp(from: -3, to: 3, frames: 4_800, sampleRate: 48_000, rampSeconds: 0.05)
        XCTAssertEqual(ramp.count, 4_800)
        XCTAssertEqual(ramp.first!, pow(10, -3.0 / 20), accuracy: 1e-9)
        XCTAssertEqual(ramp.last!, pow(10, 3.0 / 20), accuracy: 1e-9)
        for index in 1..<ramp.count {
            XCTAssertGreaterThanOrEqual(ramp[index] + 1e-12, ramp[index - 1])
        }
    }
}

// MARK: - Psychoacoustics and acoustics

final class AEDSPPsychoacousticsTests: XCTestCase {

    func testISO226ContourBoostsBassAtLowLevels() {
        let contour = ISO226ContourSolver.contour(phonLevel: 40, maximumBoostDB: 12)
        let low = contour.gainsDB[0]
        let reference = contour.gainsDB[5]
        XCTAssertGreaterThan(low, reference)
        XCTAssertLessThanOrEqual(low, 12)
        XCTAssertEqual(contour.frequencies.count, contour.gainsDB.count)
    }

    func testCrossfeedZeroIsPassthroughDesign() {
        let settings = CrossfeedDesigner.design(amount: 0, sampleRate: 48_000)
        XCTAssertEqual(settings.amount, 0)
        XCTAssertFalse(CrossfeedDesigner.isEffective(amount: 0))
        XCTAssertTrue(CrossfeedDesigner.isEffective(amount: 0.3))
    }

    func testSpeakerProtectionForBuiltInSpeaker() {
        let plan = SpeakerProtectionPlanner.plan(for: .builtInSpeaker, userEnabledBassEnhancement: true)
        XCTAssertEqual(plan.highPassHz, 90)
        XCTAssertTrue(plan.isBassEnhancementEnabled)
        let band = SpeakerProtectionPlanner.protectionBand(for: plan)
        XCTAssertEqual(band.type, .highPass)
    }

    func testGenericHeadphoneProfileDoesNotClaimCorrection() {
        let profile = AEHeadphoneProfileRegistry.genericOutput
        XCTAssertFalse(profile.provenance.allowsModelSpecificClaim)
        XCTAssertTrue(profile.disclosure.contains("does not correct"))
        XCTAssertNil(AEHeadphoneProfileRegistry.validatedProfile(forDeviceID: "unknown-device"))
    }
}

final class AEDSPAcousticsTests: XCTestCase {

    func testPresetProfilesAreOrderedBySize() {
        let studio = RoomGeometryModel.profile(for: .studio)
        let concert = RoomGeometryModel.profile(for: .concert)
        XCTAssertLessThan(studio.rt60MidSeconds, concert.rt60MidSeconds)
        XCTAssertLessThan(studio.geometry.volumeCubicMeters, concert.geometry.volumeCubicMeters)
        XCTAssertFalse(RoomGeometryModel.profile(for: .original).isEnabled)
    }

    func testEarlyReflectionsAreSortedAndPhysical() {
        let profile = RoomGeometryModel.profile(for: .concert)
        let reflections = ImageSourceCalculator.reflections(for: profile)
        XCTAssertFalse(reflections.isEmpty)
        XCTAssertEqual(reflections.map(\.delaySeconds), reflections.map(\.delaySeconds).sorted())
        XCTAssertTrue(reflections.allSatisfy { $0.delaySeconds >= 0 && $0.gain >= 0 && $0.gain <= 1 })
        XCTAssertGreaterThan(reflections.first!.delaySeconds, 0)
    }

    func testFDNDelaysAreMutuallyPrimeAt44k() {
        let profile = RoomGeometryModel.profile(for: .concert)
        let parameters = FDNParameterSolver.solve(profile: profile, sampleRate: 44_100)
        XCTAssertEqual(parameters.lineCount, 8)
        let samples = parameters.delayMilliseconds.map { Int(($0 / 1_000 * 44_100).rounded()) }
        for i in 0..<samples.count {
            for j in (i + 1)..<samples.count {
                XCTAssertEqual(greatestCommonDivisor(samples[i], samples[j]), 1)
            }
        }
        let gains = FDNParameterSolver.feedbackGains(parameters: parameters)
        XCTAssertTrue(gains.mid.allSatisfy { $0 > 0 && $0 < 1 })
        XCTAssertLessThan(parameters.rt60HighSeconds, parameters.rt60LowSeconds)
    }

    private func greatestCommonDivisor(_ a: Int, _ b: Int) -> Int {
        var x = abs(a), y = abs(b)
        while y != 0 { (x, y) = (y, x % y) }
        return x
    }

    func testSabineEstimateIsFinite() {
        let profile = RoomGeometryModel.profile(for: .theater)
        let rt60 = RoomGeometryModel.sabineRT60(geometry: profile.geometry)
        XCTAssertGreaterThan(rt60, 0.1)
        XCTAssertLessThan(rt60, 12)
    }
}

// MARK: - Helpers

private func rms(_ samples: [Double], from: Int, to: Int) -> Double {
    let start = max(0, min(from, samples.count))
    let end = max(start, min(to, samples.count))
    guard end > start else { return 0 }
    var sum = 0.0
    for index in start..<end { sum += samples[index] * samples[index] }
    return (sum / Double(end - start)).squareRoot()
}
