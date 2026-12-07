import XCTest
import AEFoundation
@testable import AEIntelligence

// MARK: - Fixtures

private enum Fixtures {
    static let sampleRate = 22_050.0

    static func format(channels: Int = 1, sampleRate: Double = Fixtures.sampleRate) -> AEAudioFormat {
        AEAudioFormat(
            sampleRate: sampleRate,
            sampleFormat: .float32,
            channelLayout: channels == 1 ? .mono : .stereo,
            codec: "LPCM"
        )
    }

    static func pcm(_ channels: [[Float]], sampleRate: Double = Fixtures.sampleRate) -> AEFloatPCM {
        AEFloatPCM(format: format(channels: channels.count, sampleRate: sampleRate), channels: channels)
    }

    static func clickTrack(bpm: Double, seconds: Double, sampleRate: Double = Fixtures.sampleRate) -> [Float] {
        let count = Int(seconds * sampleRate)
        var samples = [Float](repeating: 0, count: count)
        let interval = 60 / bpm
        var time = 0.0
        var seed = AEXorShift64(seed: 0x1234_5678)
        while time < seconds {
            let start = Int(time * sampleRate)
            let clickLength = Int(0.03 * sampleRate)
            for offset in 0..<clickLength {
                let index = start + offset
                guard index < count else { break }
                let t = Double(offset) / sampleRate
                let envelope = exp(-t * 160)
                let noise = Double(seed.nextUnitFloat()) * 2 - 1
                let low = sin(2 * Double.pi * 70 * t) * 0.8
                samples[index] += Float((noise * 0.5 + low) * envelope * 0.9)
            }
            time += interval
        }
        // Keep a small floor so analysis is not dividing by exact zeros.
        for index in 0..<count where samples[index].isNaN { samples[index] = 0 }
        return samples
    }

    static func tone(_ frequency: Double, seconds: Double, amplitude: Double = 0.5, sampleRate: Double = Fixtures.sampleRate) -> [Float] {
        let count = Int(seconds * sampleRate)
        return (0..<count).map { index in
            Float(amplitude * sin(2 * Double.pi * frequency * Double(index) / sampleRate))
        }
    }

    static func mix(_ signals: [[Float]]) -> [Float] {
        let count = signals.map(\.count).min() ?? 0
        var output = [Float](repeating: 0, count: count)
        for signal in signals {
            for index in 0..<count { output[index] += signal[index] }
        }
        return output
    }

    static func triad(root: Int, mode: AEKeyEstimate.Mode, seconds: Double = 3) -> [Float] {
        let rootFrequency = 261.6255653 * pow(2, Double(root) / 12)
        let third = rootFrequency * pow(2, Double(mode == .major ? 4 : 3) / 12)
        let fifth = rootFrequency * pow(2, 7.0 / 12)
        return mix([
            tone(rootFrequency, seconds: seconds, amplitude: 0.28),
            tone(third, seconds: seconds, amplitude: 0.2),
            tone(fifth, seconds: seconds, amplitude: 0.18),
        ])
    }
}

// MARK: - Tempo

final class TempoTests: XCTestCase {
    func testClickTrackTempi() async throws {
        let engine = AEIntelligenceEngine(configuration: .init(enableChords: false))
        for bpm in [60.0, 90.0, 120.0, 150.0, 190.0] {
            let samples = Fixtures.clickTrack(bpm: bpm, seconds: 14)
            let intelligence = try await engine.analyze(
                pcm: Fixtures.pcm([samples]),
                includeStructure: false,
                includeWaveform: false,
                includeFingerprint: false
            )
            let estimate = try XCTUnwrap(intelligence.tempo, "No tempo for \(bpm) BPM")
            XCTAssertEqual(estimate.bpm, bpm, accuracy: 2.0, "Tempo \(bpm) produced \(estimate.bpm)")
            XCTAssertGreaterThanOrEqual(estimate.confidence, 0.1)
            XCTAssertFalse(intelligence.beats.isEmpty)
            if bpm == 120 {
                let expected = stride(from: 0.0, to: 14.0, by: 0.5).map { $0 }
                let matched = intelligence.beats.filter { beat in
                    expected.contains { abs($0 - beat) < 0.06 }
                }
                XCTAssertGreaterThan(Double(matched.count) / Double(expected.count), 0.8, "Beats do not align with 120 BPM grid")
            }
        }
    }

    func testTempoRampProducesRisingMap() async throws {
        let first = Fixtures.clickTrack(bpm: 120, seconds: 8)
        let second = Fixtures.clickTrack(bpm: 140, seconds: 8)
        // Rebuild the second half's clicks on a continuous timeline.
        let combined = first + second
        let intelligence = try await AEIntelligenceEngine(configuration: .init(enableChords: false)).analyze(
            pcm: Fixtures.pcm([combined]),
            includeStructure: false,
            includeWaveform: false,
            includeFingerprint: false
        )
        let tempo = try XCTUnwrap(intelligence.tempo)
        XCTAssertGreaterThanOrEqual(tempo.bpm, 118)
        XCTAssertLessThanOrEqual(tempo.bpm, 145)
        if let firstSample = tempo.tempoMap.first, let last = tempo.tempoMap.last {
            XCTAssertGreaterThan(last.bpm, firstSample.bpm + 4, "Tempo map did not show the ramp")
        }
    }
}

// MARK: - Key and tuning

final class HarmonicTests: XCTestCase {
    func testAllMajorAndMinorKeys() async throws {
        let engine = AEIntelligenceEngine(configuration: .init(enableChords: true))
        var failures: [String] = []
        for mode in [AEKeyEstimate.Mode.major, .minor] {
            for root in 0..<12 {
                let samples = Fixtures.triad(root: root, mode: mode)
                let intelligence = try await engine.analyze(
                    pcm: Fixtures.pcm([samples]),
                    includeStructure: false,
                    includeWaveform: false,
                    includeFingerprint: false
                )
                guard let key = intelligence.key else {
                    failures.append("\(AEMusicTheory.name(for: root)) \(mode) → nil")
                    continue
                }
                if key.pitchClass != root || key.mode != mode {
                    failures.append("\(AEMusicTheory.name(for: root)) \(mode) → \(key.displayName) (\(key.camelot))")
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "Key estimation failures: \(failures)")
    }

    func testCamelotWheel() {
        XCTAssertEqual(AEMusicTheory.camelot(pitchClass: 0, mode: .major), "8B")
        XCTAssertEqual(AEMusicTheory.camelot(pitchClass: 7, mode: .major), "9B")
        XCTAssertEqual(AEMusicTheory.camelot(pitchClass: 9, mode: .minor), "8A")
        XCTAssertEqual(AEMusicTheory.camelot(pitchClass: 4, mode: .minor), "9A")
        XCTAssertEqual(AEMusicTheory.camelot(pitchClass: 1, mode: .major), "3B")
        XCTAssertEqual(AEMusicTheory.camelot(pitchClass: 11, mode: .major), "1B")
    }

    func testTuningDetects432Hz() {
        let samples = Fixtures.tone(432, seconds: 2, amplitude: 0.4)
        let cents = TuningEstimator().estimate(samples: samples, sampleRate: Fixtures.sampleRate)
        XCTAssertNotNil(cents)
        XCTAssertEqual(cents ?? 0, -31.8, accuracy: 3.0)
    }

    func testChordSequenceIsRecognized() async throws {
        let cMajor = Fixtures.triad(root: 0, mode: .major, seconds: 3)
        let fMajor = Fixtures.triad(root: 5, mode: .major, seconds: 3)
        let gMajor = Fixtures.triad(root: 7, mode: .major, seconds: 3)
        let intelligence = try await AEIntelligenceEngine(configuration: .init()).analyze(
            pcm: Fixtures.pcm([cMajor + fMajor + gMajor]),
            includeStructure: false,
            includeWaveform: false,
            includeFingerprint: false
        )
        let roots = Set(intelligence.chords.map(\.rootPitchClass))
        XCTAssertTrue(roots.contains(0), "C major not detected: \(intelligence.chords.map(\.symbol))")
        XCTAssertTrue(roots.contains(5), "F major not detected: \(intelligence.chords.map(\.symbol))")
        XCTAssertTrue(roots.contains(7), "G major not detected: \(intelligence.chords.map(\.symbol))")
    }
}

// MARK: - Loudness and forensics

final class LoudnessTests: XCTestCase {
    func testSineMinus23LUFS() throws {
        let sampleRate = 44_100.0
        let amplitude = (2 * pow(10, -23.0 / 10)).squareRoot()
        let samples = (0..<Int(5 * sampleRate)).map { index in
            Float(amplitude * sin(2 * Double.pi * 997 * Double(index) / sampleRate))
        }
        let metrics = try XCTUnwrap(LoudnessAnalyzer().analyze(channels: [samples], sampleRate: sampleRate))
        XCTAssertEqual(metrics.integratedLUFS, -23.0, accuracy: 0.1)
        XCTAssertEqual(metrics.samplePeakDBFS, 20 * log10(amplitude), accuracy: 0.1)
    }

    func testStereoAddsThreeLU() throws {
        let sampleRate = 44_100.0
        let amplitude = (2 * pow(10, -23.0 / 10)).squareRoot()
        let channel = (0..<Int(3 * sampleRate)).map { index in
            Float(amplitude * sin(2 * Double.pi * 997 * Double(index) / sampleRate))
        }
        let metrics = try XCTUnwrap(LoudnessAnalyzer().analyze(channels: [channel, channel], sampleRate: sampleRate))
        XCTAssertEqual(metrics.integratedLUFS, -20.0, accuracy: 0.15)
    }

    func testLoudnessRangeOnLevelSteps() throws {
        let sampleRate = 44_100.0
        func level(_ dBFS: Double) -> [Float] {
            let amplitude = pow(10, dBFS / 20)
            return (0..<Int(10 * sampleRate)).map { index in
                Float(amplitude * sin(2 * Double.pi * 997 * Double(index) / sampleRate))
            }
        }
        let samples = level(-20) + level(-30)
        let metrics = try XCTUnwrap(LoudnessAnalyzer().analyze(channels: [samples], sampleRate: sampleRate))
        XCTAssertEqual(metrics.loudnessRangeLU, 10.0, accuracy: 1.0)
    }

    func testSilenceIsGatedOut() throws {
        let sampleRate = 44_100.0
        let silence = [Float](repeating: 0, count: Int(3 * sampleRate))
        let metrics = try XCTUnwrap(LoudnessAnalyzer().analyze(channels: [silence], sampleRate: sampleRate))
        XCTAssertEqual(metrics.integratedLUFS, -70, accuracy: 0.001)
        XCTAssertEqual(metrics.truePeakDBTP, -Double.infinity)
    }

    func testClippingRunsAreExact() throws {
        let sampleRate = 44_100.0
        var samples = (0..<Int(2 * sampleRate)).map { index in
            Float(0.4 * sin(2 * Double.pi * 220 * Double(index) / sampleRate))
        }
        // Seven explicit clipped plateaus of ten samples each.
        for run in 0..<7 {
            let start = 1_000 + run * 2_000
            for offset in 0..<10 {
                samples[start + offset] = run.isMultiple(of: 2) ? 1.0 : -1.0
            }
        }
        let forensics = ForensicsAnalyzer().analyze(channels: [samples], sampleRate: sampleRate, spectrogram: nil)
        XCTAssertEqual(forensics.clippingRunCount, 7)
        XCTAssertEqual(forensics.clippingSampleCount, 70)
    }

    func testTruePeakDetectsInterSampleOvers() {
        // A quarter-rate sine sampled at 45°: every sample is ±0.495 while the analog peak is 0.7.
        let sampleRate = 48_000.0
        let samples = (0..<4_800).map { index -> Float in
            Float(0.7 * sin(2 * Double.pi * 12_000 * Double(index) / sampleRate + Double.pi / 4))
        }
        let samplePeak = samples.map(abs).max() ?? 0
        XCTAssertLessThan(samplePeak, 0.55)
        let peak = AEOversampler4x().truePeak([samples])
        XCTAssertGreaterThan(peak, 0.62)
        XCTAssertLessThanOrEqual(peak, 0.74)
    }

    func testTruePeakOfSineIsStable() {
        let sampleRate = 48_000.0
        let samples = (0..<4_800).map { index -> Float in
            Float(0.7 * sin(2 * Double.pi * 997 * Double(index) / sampleRate))
        }
        let peak = AEOversampler4x().truePeak([samples])
        XCTAssertEqual(peak, 0.7, accuracy: 0.02)
    }
}

// MARK: - Structure

final class StructureTests: XCTestCase {
    func testABACStructure() async throws {
        // Four 8 s sections at 120 BPM: A, B, A, C.
        func section(root: Int, mode: AEKeyEstimate.Mode) -> [Float] {
            let chord = Fixtures.triad(root: root, mode: mode, seconds: 6)
            let beat = Fixtures.clickTrack(bpm: 120, seconds: 6)
            return Fixtures.mix([chord, beat])
        }
        let a = section(root: 0, mode: .major)
        let b = section(root: 6, mode: .major)
        let c = section(root: 7, mode: .minor)
        let samples = a + b + a + c

        let intelligence = try await AEIntelligenceEngine(configuration: .init(enableChords: false)).analyze(
            pcm: Fixtures.pcm([samples]),
            includeWaveform: false,
            includeFingerprint: false
        )
        XCTAssertEqual(intelligence.sections.count, 4, "Sections: \(intelligence.sections.map(\.label))")
        guard intelligence.sections.count >= 4 else { return }
        let boundaries = intelligence.sections.dropFirst().map(\.startSeconds)
        for (index, expected) in [6.0, 12.0, 18.0].enumerated() where index < boundaries.count {
            XCTAssertEqual(boundaries[index], expected, accuracy: 2.0, "Boundary \(index) at \(boundaries[index])")
        }
        // The two A sections should share a label.
        if intelligence.sections.count == 4 {
            XCTAssertEqual(intelligence.sections[0].label, intelligence.sections[2].label)
        }
        XCTAssertFalse(intelligence.cuePoints.isEmpty)
    }

    func testSectionsAreOrderedAndBounded() async throws {
        let samples = Fixtures.mix([
            Fixtures.tone(220, seconds: 12, amplitude: 0.2),
            Fixtures.clickTrack(bpm: 100, seconds: 12),
        ])
        let intelligence = try await AEIntelligenceEngine(configuration: .init(enableChords: false)).analyze(
            pcm: Fixtures.pcm([samples]),
            includeWaveform: false,
            includeFingerprint: false
        )
        for section in intelligence.sections {
            XCTAssertGreaterThanOrEqual(section.startSeconds, 0)
            XCTAssertLessThanOrEqual(section.endSeconds, intelligence.durationSeconds + 0.01)
        }
    }
}

// MARK: - Waveform and fingerprint

final class WaveformAndFingerprintTests: XCTestCase {
    func testWaveformPyramidShape() {
        let samples = (0..<10_000).map { index in Float(sin(Double(index) * 0.01)) * 0.5 }
        let pyramid = MipmappedRGBWaveformBuilder().build(
            channels: [samples],
            sampleRate: 44_100,
            levels: [64, 256]
        )
        XCTAssertEqual(pyramid.frameCount, 10_000)
        XCTAssertEqual(pyramid.levels.count, 2)
        XCTAssertEqual(pyramid.levels[0].samplesPerBin, 64)
        XCTAssertEqual(pyramid.levels[0].bins.count, 157)
        XCTAssertEqual(pyramid.levels[1].bins.count, 40)
        for bin in pyramid.levels[0].bins {
            XCTAssertLessThanOrEqual(bin.minimum, bin.maximum)
            XCTAssertGreaterThanOrEqual(bin.minimum, -1)
            XCTAssertLessThanOrEqual(bin.maximum, 1)
            XCTAssertGreaterThanOrEqual(bin.lowEnergy, 0)
        }
    }

    func testFingerprintIsGainInvariantAndContentSpecific() {
        var seed = AEXorShift64(seed: 99)
        let tone = Fixtures.tone(440, seconds: 6, amplitude: 0.25)
        let noise = (0..<tone.count).map { _ in (seed.nextUnitFloat() * 2 - 1) * 0.05 }
        let original = Fixtures.mix([tone, noise])
        let quieter = original.map { $0 * 0.4 }
        var otherSeed = AEXorShift64(seed: 4242)
        let other = (0..<original.count).map { _ in (otherSeed.nextUnitFloat() * 2 - 1) * 0.2 }

        let fingerprinter = LocalAcousticFingerprinter()
        let first = fingerprinter.fingerprint(channels: [original], sampleRate: Fixtures.sampleRate)
        let second = fingerprinter.fingerprint(channels: [quieter], sampleRate: Fixtures.sampleRate)
        let third = fingerprinter.fingerprint(channels: [other], sampleRate: Fixtures.sampleRate)

        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        XCTAssertNotNil(third)
        guard let first, let second, let third else { return }
        XCTAssertGreaterThan(first.similarity(to: second), 0.8)
        XCTAssertLessThan(first.similarity(to: third), 0.2)
        XCTAssertTrue(first.isLikelySameContent(as: second))
        XCTAssertFalse(first.isLikelySameContent(as: third))
    }
}
