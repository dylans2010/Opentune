import XCTest
import AEFoundation
import AECodec
import AEDSP
import AEOptimization
import AEHardware
@testable import AEPlayback

final class PlaybackTests: XCTestCase {

    // MARK: Helpers

    private func sine(frequency: Double, seconds: Double, sampleRate: Double, amplitude: Double = 0.2) -> [Double] {
        let count = Int(seconds * sampleRate)
        return (0..<count).map { index in
            amplitude * sin(2 * .pi * frequency * Double(index) / sampleRate)
        }
    }

    private func pcm(planes: [[Double]], sampleRate: Double = 44_100, bitDepth: AESampleFormat = .int16) -> AEIntegerPCM {
        let scale = Double(Int64(1) << (bitDepth.bitDepth - 1))
        let channels = planes.map { plane in plane.map { Int32((max(-1, min(0.999999, $0)) * scale).rounded()) } }
        let format = AEAudioFormat(
            sampleRate: sampleRate,
            sampleFormat: bitDepth,
            channelLayout: planes.count == 1 ? .mono : .stereo,
            codec: "LPCM"
        )
        return AEIntegerPCM(format: format, channels: channels)
    }

    private func rms(_ samples: ArraySlice<Double>) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(0) { $0 + $1 * $1 }
        return (sum / Double(samples.count)).squareRoot()
    }

    private func decibels(_ ratio: Double) -> Double {
        ratio > 0 ? 20 * log10(ratio) : -200
    }

    // MARK: Original Audio

    func testOriginalAudioIsBitIdentical() throws {
        let source = pcm(planes: [sine(frequency: 440, seconds: 0.5, sampleRate: 44_100), sine(frequency: 660, seconds: 0.5, sampleRate: 44_100)])
        let controller = OriginalAudioBypassController()
        let result = controller.render(source)
        XCTAssertTrue(result.isBitIdentical)
        XCTAssertEqual(result.maximumSampleDifference, 0)
        XCTAssertTrue(result.pcm.isBitIdentical(to: source))

        XCTAssertThrowsError(try controller.render(source, outputSampleRate: 48_000))
    }

    func testHostOriginalAudioRendersExactSourcePCM() async throws {
        let source = pcm(planes: [sine(frequency: 220, seconds: 0.1, sampleRate: 44_100), sine(frequency: 330, seconds: 0.1, sampleRate: 44_100)])
        let host = AEUnifiedPlaybackHost(processingMode: .originalAudio)
        let provenance = AESourceProvenance(
            sourceContainer: "wav", sourceCodec: "LPCM", sampleRate: 44_100, bitDepth: 16, channelCount: 2,
            sourceDigest: AESHA256.hexDigest(Data())
        )
        let audio = AELoadedAudio(
            pcm: source,
            provenance: provenance,
            track: AETrackDescriptor(id: "t1", title: "Test"),
            decoderName: "LPCM"
        )
        await host.load(audio)
        let nullResult = try await host.verifyOriginalAudioNull()
        XCTAssertTrue(nullResult.isBitIdentical)

        try await host.play()
        let rendered = try await host.renderBlock(frames: source.frameCount)
        XCTAssertEqual(rendered.maximumDifference(from: source), 0)
        let stillPlaying = await host.isPlaying
        XCTAssertFalse(stillPlaying)
    }

    func testAELCRoundTripRendersSamples() async throws {
        let source = pcm(
            planes: [
                sine(frequency: 440, seconds: 0.25, sampleRate: 44_100),
                sine(frequency: 880, seconds: 0.25, sampleRate: 44_100),
            ],
            bitDepth: .int24
        )
        let encoded = try AELCEncoder.encode(source, profile: .balanced)
        let decoded = try AELCDecoder.decode(encoded.data, sampleRate: 44_100).pcm
        XCTAssertTrue(decoded.isBitIdentical(to: source))

        let host = AEUnifiedPlaybackHost(processingMode: .originalAudio)
        let provenance = AESourceProvenance(
            sourceContainer: "ae", sourceCodec: "AELC", sampleRate: 44_100, bitDepth: 24,
            channelCount: 2, sourceDigest: AESHA256.hexDigest(encoded.data), isNativeContainer: true
        )
        try await host.loadAndPlay(AELoadedAudio(pcm: decoded, provenance: provenance, track: AETrackDescriptor(id: "ae", title: "AE")))
        let rendered = try await host.renderBlock(frames: decoded.frameCount)
        XCTAssertTrue(rendered.isBitIdentical(to: source))
    }

    // MARK: Dual deck

    func testEqualPowerCrossfadeKeepsConstantPower() {
        let frames = 20_000
        let fade = 20_000
        let a = (0..<frames).map { 0.3 * sin(2 * .pi * 440 * Double($0) / 48_000) }
        let b = (0..<frames).map { 0.3 * sin(2 * .pi * 613 * Double($0) / 48_000) }
        let settings = AEDualDeckSettings(
            sampleRate: 48_000,
            crossfadeSeconds: Double(fade) / 48_000,
            ceilingDBTP: 0,
            isBassSwapEnabled: false,
            isDuckingEnabled: false
        )
        let result = DualDeckScheduler().render(
            deckA: AEDeckSource(id: "A", channels: [a, a]),
            deckB: AEDeckSource(id: "B", channels: [b, b]),
            settings: settings,
            frames: frames
        )
        let window = frames / 8
        var levels: [Double] = []
        for index in 0..<8 {
            let start = index * window
            let end = min(frames, start + window)
            levels.append(rms(result.channels[0][start..<end]))
        }
        let reference = levels[0]
        for level in levels {
            XCTAssertLessThan(abs(decibels(level / reference)), 0.5, "Crossfade power varied: \(levels)")
        }
        XCTAssertTrue(result.staysUnderCeiling)
    }

    func testDualDeckNeverExceedsCeiling() {
        let frames = 8_000
        let a = (0..<frames).map { 0.95 * sin(2 * .pi * 100 * Double($0) / 48_000) }
        let settings = AEDualDeckSettings(
            sampleRate: 48_000,
            crossfadeSeconds: 0.05,
            ceilingDBTP: -6,
            isBassSwapEnabled: false,
            isDuckingEnabled: false
        )
        let result = DualDeckScheduler().render(
            deckA: AEDeckSource(id: "A", channels: [a, a]),
            deckB: AEDeckSource(id: "B", channels: [a, a]),
            settings: settings,
            frames: frames
        )
        XCTAssertTrue(result.staysUnderCeiling)
        XCTAssertLessThanOrEqual(result.peak, pow(10, -6.0 / 20) + 1e-9)
    }

    func testBassSwapKeepsLowEnergyContinuous() {
        let frames = 30_000
        let low = (0..<frames).map { 0.3 * sin(2 * .pi * 60 * Double($0) / 48_000) }
        // A very high tone on both decks should not disturb the low band measurement.
        let settings = AEDualDeckSettings(
            sampleRate: 48_000,
            crossfadeSeconds: Double(frames) / 48_000,
            ceilingDBTP: 0,
            bassSwapFrequency: 180,
            isBassSwapEnabled: true,
            isDuckingEnabled: false
        )
        let result = DualDeckScheduler().render(
            deckA: AEDeckSource(id: "A", channels: [low, low]),
            deckB: AEDeckSource(id: "B", channels: [low, low]),
            settings: settings,
            frames: frames
        )
        var lowLevels: [Double] = []
        var state = AEBiquadState()
        let coefficients = AEBiquadCoefficients.lowPass(frequency: 180, sampleRate: 48_000, q: 0.7071)
        var lowBand = [Double](repeating: 0, count: frames)
        for frame in 0..<frames {
            lowBand[frame] = coefficients.process(&state, result.channels[0][frame])
        }
        let window = frames / 10
        for index in 0..<10 {
            lowLevels.append(rms(lowBand[(index * window)..<((index + 1) * window)]))
        }
        let reference = lowLevels[0]
        for level in lowLevels {
            XCTAssertLessThan(abs(decibels(level / reference)), 1.0, "Bass energy changed during swap: \(lowLevels)")
        }
    }

    func testVoiceBusDucksMidBand() {
        let frames = 48_000
        let program = (0..<frames).map { 0.25 * sin(2 * .pi * 1_000 * Double($0) / 48_000) }
        let voice = (0..<frames).map { 0.3 * sin(2 * .pi * 180 * Double($0) / 48_000) }
        let settings = AEDualDeckSettings(
            sampleRate: 48_000,
            crossfadeSeconds: 1,
            ceilingDBTP: 0,
            isBassSwapEnabled: false,
            duckingDepthDB: 9,
            isDuckingEnabled: true
        )
        let ducked = DualDeckScheduler().render(
            deckA: AEDeckSource(id: "A", channels: [program, program]),
            deckB: nil,
            voice: AEVoiceBusSource(channels: [voice, voice]),
            settings: settings,
            frames: frames
        )
        var unduckSettings = settings
        unduckSettings.isDuckingEnabled = false
        let clean = DualDeckScheduler().render(
            deckA: AEDeckSource(id: "A", channels: [program, program]),
            deckB: nil,
            voice: nil,
            settings: unduckSettings,
            frames: frames
        )

        // Measure 1 kHz band energy after the attack has settled.
        func midBandRMS(_ channels: [[Double]]) -> Double {
            var state = AEBiquadState()
            var second = AEBiquadState()
            let high = AEBiquadCoefficients.highPass(frequency: 800, sampleRate: 48_000, q: 0.7071)
            let low = AEBiquadCoefficients.lowPass(frequency: 1_250, sampleRate: 48_000, q: 0.7071)
            var filtered: [Double] = []
            for sample in channels[0] {
                filtered.append(low.process(&second, high.process(&state, sample)))
            }
            return rms(filtered[24_000..<frames])
        }
        let duckedLevel = midBandRMS(ducked.channels)
        let cleanLevel = midBandRMS(clean.channels)
        XCTAssertGreaterThan(abs(decibels(duckedLevel / cleanLevel)), 5.0, "Ducking did not attenuate the mid band")
        XCTAssertFalse(ducked.duckGainCurve.isEmpty)
    }

    // MARK: Host behavior

    func testSeekAndPositionAreAccurate() async throws {
        let source = pcm(planes: [sine(frequency: 440, seconds: 1, sampleRate: 44_100), sine(frequency: 440, seconds: 1, sampleRate: 44_100)])
        let host = AEUnifiedPlaybackHost(processingMode: .adaptive)
        let provenance = AESourceProvenance(
            sourceContainer: "wav", sourceCodec: "LPCM", sampleRate: 44_100, bitDepth: 16, channelCount: 2,
            sourceDigest: AESHA256.hexDigest(Data())
        )
        await host.load(AELoadedAudio(pcm: source, provenance: provenance, track: AETrackDescriptor(id: "t", title: "T")))
        try await host.seek(toFrame: 22_050)
        let position = await host.positionFrames
        XCTAssertEqual(position, 22_050)
        let seconds = await host.positionSeconds
        XCTAssertEqual(seconds, 0.5, accuracy: 1e-9)
    }

    func testSignalPathClassification() async throws {
        let source = pcm(planes: [sine(frequency: 440, seconds: 0.1, sampleRate: 44_100), sine(frequency: 440, seconds: 0.1, sampleRate: 44_100)])
        let provenance = AESourceProvenance(
            sourceContainer: "wav", sourceCodec: "LPCM", sampleRate: 44_100, bitDepth: 16, channelCount: 2,
            sourceDigest: AESHA256.hexDigest(Data())
        )
        let bluetooth = AEHardwareRoute(
            id: "bt", name: "AirPods", transport: .bluetooth, nominalSampleRate: 48_000
        )

        let bypassHost = AEUnifiedPlaybackHost(processingMode: .originalAudio)
        await bypassHost.load(AELoadedAudio(pcm: source, provenance: provenance, track: AETrackDescriptor(id: "t", title: "T")))
        let bypassReport = await bypassHost.buildSignalPath(route: bluetooth)
        XCTAssertEqual(bypassReport.fidelity, .unprocessedApplicationOutput)
        XCTAssertFalse(bypassReport.limitations.isEmpty)

        let dac = AEHardwareRoute(
            id: "usb", name: "USB DAC", transport: .usbDAC, nominalSampleRate: 44_100, isExclusive: true
        )
        let exclusiveReport = await bypassHost.buildSignalPath(route: dac)
        XCTAssertEqual(exclusiveReport.fidelity, .bitPerfectHardwarePath)

        let adaptiveHost = AEUnifiedPlaybackHost(processingMode: .adaptive)
        await adaptiveHost.load(AELoadedAudio(pcm: source, provenance: provenance, track: AETrackDescriptor(id: "t", title: "T")))
        let adaptiveReport = await adaptiveHost.buildSignalPath(route: dac)
        XCTAssertEqual(adaptiveReport.fidelity, .enhancedAudioExperience)
        XCTAssertTrue(adaptiveReport.nodes.contains { $0.id == "limiter" })
    }

    // MARK: Watchdog

    func testQualityShedderStepsDownUnderPressure() async {
        let shedder = GracefulQualityShedder(minimumStepInterval: 0)
        let telemetry = AERealtimeTelemetry(
            renderTimeMicroseconds: 900,
            peakRenderTimeMicroseconds: 900,
            budgetMicroseconds: 1_000,
            underrunCount: 0,
            sampleRate: 48_000,
            framesPerQuantum: 48
        )
        let stepped = await shedder.evaluate(telemetry)
        XCTAssertGreaterThan(stepped.shedLevel, 0)
        let after = await shedder.evaluate(telemetry)
        XCTAssertGreaterThanOrEqual(after.shedLevel, stepped.shedLevel)
    }

    func testBudgetMonitorP95AndTelemetry() {
        var monitor = RealTimeBudgetMonitor(sampleRate: 48_000, framesPerQuantum: 256)
        for index in 0..<100 { monitor.record(renderMicroseconds: Double(index) * 5) }
        XCTAssertEqual(monitor.quantumBudgetMicroseconds, 256.0 / 48_000 * 1_000_000, accuracy: 1e-6)
        XCTAssertGreaterThan(monitor.p95Microseconds, 400)
        XCTAssertLessThanOrEqual(monitor.p95Microseconds, 500)
        XCTAssertEqual(monitor.renderCount, 100)
        XCTAssertEqual(monitor.telemetry().framesPerQuantum, 256)
    }
}
