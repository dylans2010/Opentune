import XCTest
import Foundation
import AEFoundation
import AEStudio

// MARK: - Helpers

private func monoStem(id: String, samples: [Double]) -> AEStudioStem {
    AEStudioStem(id: id, role: id, name: id, origin: .studioNative, channels: [samples])
}

private func tempDirectory(_ name: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("AEStudioTests-\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func sine(frames: Int, frequency: Double = 440, amplitude: Double = 0.5, sampleRate: Double = 48_000) -> [Double] {
    (0..<frames).map { amplitude * sin(2 * .pi * frequency * Double($0) / sampleRate) }
}

// MARK: - Mixer

final class MultiStemSyncMixerTests: XCTestCase {
    private let sampleRate = 48_000.0
    private let frames = 2_048

    private func makeMixer(stemCount: Int = 2) throws -> (MultiStemSyncMixer, [[Double]]) {
        var sources: [[Double]] = []
        var stems: [AEStudioStem] = []
        for index in 0..<stemCount {
            let samples = sine(frames: frames, frequency: 220 * Double(index + 1), amplitude: 0.4 / Double(index + 1))
            sources.append(samples)
            stems.append(monoStem(id: "stem-\(index)", samples: samples))
        }
        let mixer = try MultiStemSyncMixer(stems: stems, sampleRate: sampleRate)
        return (mixer, sources)
    }

    func testUnityRenderIsTheEqualPowerSumOfStems() throws {
        let (mixer, sources) = try makeMixer()
        let output = try mixer.renderAll()
        XCTAssertEqual(output.count, 2)
        XCTAssertEqual(output[0].count, frames)
        let centre = cos(Double.pi / 4)
        for frame in 0..<frames {
            let expected = (sources[0][frame] + sources[1][frame]) * centre
            XCTAssertEqual(output[0][frame], expected, accuracy: 1e-12)
            XCTAssertEqual(output[1][frame], expected, accuracy: 1e-12)
        }
        XCTAssertEqual(mixer.playheadFrame, frames)
        XCTAssertTrue(mixer.isAtEnd)
    }

    func testMuteRemovesOnlyThatStem() throws {
        let (mixer, sources) = try makeMixer()
        try mixer.updateSettings(for: "stem-1") { $0.isMuted = true }
        let output = try mixer.renderAll()
        XCTAssertEqual(mixer.audibleStemIDs, ["stem-0"])
        let centre = cos(Double.pi / 4)
        for frame in stride(from: 0, to: frames, by: 97) {
            XCTAssertEqual(output[0][frame], sources[0][frame] * centre, accuracy: 1e-12)
        }
    }

    func testSoloIsolatesOnlySoloedStems() throws {
        let (mixer, sources) = try makeMixer(stemCount: 3)
        try mixer.updateSettings(for: "stem-2") { $0.isSoloed = true }
        XCTAssertEqual(mixer.audibleStemIDs, ["stem-2"])
        let output = try mixer.renderAll()
        let centre = cos(Double.pi / 4)
        for frame in stride(from: 0, to: frames, by: 101) {
            XCTAssertEqual(output[0][frame], sources[2][frame] * centre, accuracy: 1e-12)
        }

        try mixer.updateSettings(for: "stem-2") { $0.isSoloed = false }
        XCTAssertEqual(mixer.audibleStemIDs, ["stem-0", "stem-1", "stem-2"])
    }

    func testMutedSoloedStemIsSilent() throws {
        let (mixer, _) = try makeMixer()
        try mixer.updateSettings(for: "stem-0") { $0.isSoloed = true; $0.isMuted = true }
        XCTAssertTrue(mixer.audibleStemIDs.isEmpty)
        let output = try mixer.renderAll()
        XCTAssertTrue(output[0].allSatisfy { $0 == 0 })
        XCTAssertTrue(output[1].allSatisfy { $0 == 0 })
    }

    func testGainAndPanLaw() throws {
        let (mixer, sources) = try makeMixer(stemCount: 1)
        try mixer.updateSettings(for: "stem-0") { $0.gainDB = -6 }
        let output = try mixer.renderAll()
        let expected = pow(10, -6.0 / 20) * cos(Double.pi / 4)
        for frame in stride(from: 0, to: frames, by: 89) {
            XCTAssertEqual(output[0][frame], sources[0][frame] * expected, accuracy: 1e-12)
        }

        try mixer.seek(toFrame: 0)
        try mixer.updateSettings(for: "stem-0") { $0.gainDB = 0; $0.pan = -1 }
        let hardLeft = try mixer.renderAll()
        XCTAssertEqual(hardLeft[0][100], sources[0][100], accuracy: 1e-12)
        XCTAssertEqual(hardLeft[1][100], 0, accuracy: 1e-12)

        try mixer.seek(toFrame: 0)
        try mixer.updateSettings(for: "stem-0") { $0.pan = 1 }
        let hardRight = try mixer.renderAll()
        XCTAssertEqual(hardRight[0][100], 0, accuracy: 1e-12)
        XCTAssertEqual(hardRight[1][100], sources[0][100], accuracy: 1e-12)
    }

    func testMinusOneHundredTwentyDecibelsIsSilence() throws {
        let (mixer, _) = try makeMixer(stemCount: 1)
        try mixer.updateSettings(for: "stem-0") { $0.gainDB = -120 }
        XCTAssertFalse(try XCTUnwrap(mixer.settings(for: "stem-0")).isAudible)
        let output = try mixer.renderAll()
        XCTAssertTrue(output[0].allSatisfy { $0 == 0 })
    }

    func testSeekKeepsStemsAlignedAndRendersFromTheNewFrame() throws {
        let (mixer, sources) = try makeMixer()
        _ = try mixer.render(frames: 512)
        XCTAssertEqual(mixer.playheadFrame, 512)
        try mixer.seek(toFrame: 1_000)
        let block = try mixer.render(frames: 256)
        let centre = cos(Double.pi / 4)
        for offset in stride(from: 0, to: 256, by: 41) {
            let expected = (sources[0][1_000 + offset] + sources[1][1_000 + offset]) * centre
            XCTAssertEqual(block[0][offset], expected, accuracy: 1e-12)
        }
        XCTAssertEqual(mixer.playheadFrame, 1_256)
    }

    func testSeekOutsideTheStemIsRejected() throws {
        let (mixer, _) = try makeMixer()
        XCTAssertThrowsError(try mixer.seek(toFrame: -1)) { error in
            XCTAssertEqual((error as? AEError)?.code, .invalidArgument)
        }
        XCTAssertThrowsError(try mixer.seek(toFrame: frames + 1)) { error in
            XCTAssertEqual((error as? AEError)?.code, .invalidArgument)
        }
        XCTAssertNoThrow(try mixer.seek(toFrame: frames))
    }

    func testUnequalStemLengthsAreRefusedRatherThanDrifting() {
        let short = monoStem(id: "a", samples: sine(frames: 100))
        let long = monoStem(id: "b", samples: sine(frames: 101))
        XCTAssertThrowsError(try MultiStemSyncMixer(stems: [short, long], sampleRate: sampleRate)) { error in
            XCTAssertEqual((error as? AEError)?.code, .invalidArgument)
        }
    }

    func testRenderPastTheEndPadsWithSilence() throws {
        let (mixer, _) = try makeMixer(stemCount: 1)
        _ = try mixer.render(frames: frames)
        let tail = try mixer.render(frames: 128)
        XCTAssertEqual(tail[0].count, 128)
        XCTAssertTrue(tail[0].allSatisfy { $0 == 0 })
        XCTAssertEqual(mixer.playheadFrame, frames)
    }

    func testUnknownStemSettingsAreRejected() throws {
        let (mixer, _) = try makeMixer()
        XCTAssertThrowsError(try mixer.setSettings(AEStemMixSettings(id: "missing"))) { error in
            XCTAssertEqual((error as? AEError)?.code, .notFound)
        }
    }
}

// MARK: - Presets

final class MixPresetStoreTests: XCTestCase {
    private var directory: URL!
    private var store: AEMixPresetStore!

    override func setUpWithError() throws {
        directory = try tempDirectory("presets")
        store = AEMixPresetStore(directory: directory)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        store = nil
    }

    private func preset(name: String, fingerprint: String, gain: Double = 0) -> AEMixPreset {
        AEMixPreset(
            name: name,
            contentFingerprint: fingerprint,
            stems: [AEStemMixSettings(id: "vocals", gainDB: gain, pan: 0.2)]
        )
    }

    func testSaveLoadRoundTrip() async throws {
        let original = preset(name: "Loud vocals", fingerprint: "digest-a", gain: -3)
        try await store.save(original)
        let loaded = try await store.presets(for: "digest-a")
        XCTAssertEqual(loaded.count, 1)
        let restored = try XCTUnwrap(loaded.first)
        XCTAssertEqual(restored.id, original.id)
        XCTAssertEqual(restored.name, original.name)
        XCTAssertEqual(restored.contentFingerprint, original.contentFingerprint)
        XCTAssertEqual(restored.stems.first?.gainDB, -3)
        XCTAssertEqual(restored.stems.first?.pan, 0.2)
        let bytes = try await store.totalBytes()
        XCTAssertGreaterThan(bytes, 0)
    }

    func testPresetsAreIsolatedPerContent() async throws {
        try await store.save(preset(name: "A1", fingerprint: "digest-a", gain: -1))
        try await store.save(preset(name: "A2", fingerprint: "digest-a", gain: -2))
        try await store.save(preset(name: "B1", fingerprint: "digest-b", gain: -3))
        let a = try await store.presets(for: "digest-a")
        let b = try await store.presets(for: "digest-b")
        XCTAssertEqual(Set(a.map(\.name)), ["A1", "A2"])
        XCTAssertEqual(b.map(\.name), ["B1"])
        let empty = try await store.presets(for: "digest-c")
        XCTAssertTrue(empty.isEmpty)
    }

    func testSavingTwiceUpdatesTheSameFile() async throws {
        let value = preset(name: "Take 1", fingerprint: "digest-a")
        try await store.save(value)
        var updated = value
        updated.name = "Take 2"
        try await store.save(updated)
        let loaded = try await store.presets(for: "digest-a")
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.name, "Take 2")
    }

    func testDeleteRemovesOnlyTheRequestedPreset() async throws {
        let first = preset(name: "One", fingerprint: "digest-a")
        let second = preset(name: "Two", fingerprint: "digest-a")
        try await store.save(first)
        try await store.save(second)
        try await store.delete(id: first.id, fingerprint: first.contentFingerprint)
        let remaining = try await store.presets(for: "digest-a")
        XCTAssertEqual(remaining.map(\.id), [second.id])
        do {
            try await store.delete(id: first.id, fingerprint: first.contentFingerprint)
            XCTFail("Deleting a missing preset must throw.")
        } catch {
            XCTAssertEqual((error as? AEError)?.code, .notFound)
        }
    }

    func testMalformedFilesAreIgnoredAndTraversalIsSanitized() async throws {
        let malformed = directory.appendingPathComponent("broken.json")
        try Data("{ not json".utf8).write(to: malformed)
        let valid = preset(name: "Valid", fingerprint: "digest-a")
        try await store.save(valid)
        let loaded = try await store.presets(for: "digest-a")
        XCTAssertEqual(loaded.map(\.id), [valid.id])

        let traversal = AEMixPreset(
            id: "../escaped",
            name: "Traversal",
            contentFingerprint: "../../digest",
            stems: []
        )
        try await store.save(traversal)
        let escaped = directory.deletingLastPathComponent().appendingPathComponent("escaped.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: escaped.path))
        let traversalPresets = try await store.presets(for: "../../digest")
        XCTAssertEqual(traversalPresets.count, 1)
    }

    func testEmptyFingerprintIsRefused() async {
        do {
            try await store.save(preset(name: "Bad", fingerprint: ""))
            XCTFail("An empty fingerprint must be refused.")
        } catch {
            XCTAssertEqual((error as? AEError)?.code, .invalidArgument)
        }
    }
}

// MARK: - Pitch and tempo

final class PitchTempoControllerTests: XCTestCase {
    private let sampleRate = 48_000.0

    func testFormantPreservationIsAccepted() throws {
        let controller = try AEPitchTempoController(
            sampleRate: sampleRate,
            channelCount: 2,
            configuration: AEPitchTempoConfiguration(speed: 1, semitones: 2, formantPreservation: true)
        )
        XCTAssertTrue(controller.configuration.formantPreservation)
    }

    func testInvalidFormatIsRejected() {
        XCTAssertThrowsError(
            try AEPitchTempoController(sampleRate: 100, channelCount: 2)
        ) { error in
            XCTAssertEqual((error as? AEError)?.code, .invalidArgument)
        }
        XCTAssertThrowsError(
            try AEPitchTempoController(sampleRate: sampleRate, channelCount: 0)
        ) { error in
            XCTAssertEqual((error as? AEError)?.code, .invalidArgument)
        }
    }

    func testUnityProcessingKeepsChannelLayoutAndProducesFiniteOutput() throws {
        let frames = 24_000
        let controller = try AEPitchTempoController(sampleRate: sampleRate, channelCount: 1)
        let input = AEFloatPCM(
            format: AEAudioFormat(sampleRate: sampleRate, sampleFormat: .float32, channelLayout: .mono),
            channels: [sine(frames: frames, frequency: 440, amplitude: 0.25).map(Float.init)]
        )
        let output = try controller.process(input)
        XCTAssertEqual(output.channelCount, 1)
        XCTAssertEqual(output.format.channelLayout, .mono)
        XCTAssertFalse(output.channels[0].isEmpty, "The kernel produced no audio at all.")
        XCTAssertTrue(output.channels[0].allSatisfy(\.isFinite))
        let ratio = Double(output.frameCount) / Double(frames)
        XCTAssertGreaterThan(ratio, 0.9, "Unity tempo must not materially change duration (got \(ratio)).")
        XCTAssertLessThan(ratio, 1.1, "Unity tempo must not materially change duration (got \(ratio)).")
    }

    func testConfigurationIsClampedToTheSupportedRange() {
        let configuration = AEPitchTempoConfiguration(speed: 99, semitones: -99)
        XCTAssertEqual(configuration.speed, 2.0)
        XCTAssertEqual(configuration.semitones, -12)
    }

    func testUpdateAcceptsFormantPreservationAfterInitialisation() throws {
        let controller = try AEPitchTempoController(sampleRate: sampleRate, channelCount: 2)
        try controller.update(AEPitchTempoConfiguration(formantPreservation: true))
        XCTAssertTrue(controller.configuration.formantPreservation)
    }

    func testFewerInputChannelsThanTheControllerIsRejected() throws {
        let controller = try AEPitchTempoController(sampleRate: sampleRate, channelCount: 2)
        let input = AEFloatPCM(
            format: AEAudioFormat(sampleRate: sampleRate, sampleFormat: .float32, channelLayout: .mono),
            channels: [[0.1, 0.2, 0.3]]
        )
        XCTAssertThrowsError(try controller.process(input)) { error in
            XCTAssertEqual((error as? AEError)?.code, .invalidArgument)
        }
    }
}
