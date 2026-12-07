import XCTest
import Foundation
@testable import AECodec
@testable import AEFormat
import AEFoundation

final class AECodecServiceTests: XCTestCase {

    // MARK: Fixtures

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AECodecTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makePCM(
        frames: Int = 1024,
        channels: Int = 2,
        bitDepth: Int = 16,
        seed: UInt64 = 0x1234_5678
    ) -> AEIntegerPCM {
        let fullScale = Double(Int64(1) << (bitDepth - 1)) - 1
        var rng = AEXorShift64(seed: seed)
        var planes: [[Int32]] = []
        for channel in 0..<channels {
            var plane = [Int32](repeating: 0, count: frames)
            for frame in 0..<frames {
                let time = Double(frame) / 44_100.0
                let tone = sin(2 * .pi * (220 + Double(channel) * 55) * time) * 0.55
                let noise = (Double(rng.nextUnitFloat()) - 0.5) * 0.08
                let value = (tone + noise) * fullScale
                plane[frame] = Int32(clamping: Int64(value.rounded()))
            }
            planes.append(plane)
        }
        let sampleFormat: AESampleFormat
        switch bitDepth {
        case 16: sampleFormat = .int16
        case 24: sampleFormat = .int24
        default: sampleFormat = .int32
        }
        let layout: AEChannelLayout
        switch channels {
        case 1: layout = .mono
        case 2: layout = .stereo
        case 6: layout = .surround51
        default: layout = .discrete(count: channels)
        }
        let format = AEAudioFormat(sampleRate: 44_100, sampleFormat: sampleFormat, channelLayout: layout)
        return AEIntegerPCM(format: format, channels: planes)
    }

    // MARK: Native codec

    func testAELCRoundTripIsBitExactAcrossWidths() throws {
        for bitDepth in [16, 24, 32] {
            let pcm = makePCM(frames: 2_048, bitDepth: bitDepth, seed: UInt64(bitDepth))
            let report = try BitExactRoundTripVerifier.verify(pcm, profile: .balanced)
            XCTAssertTrue(report.isBitExact, "\(bitDepth)-bit round trip: \(report.diff.summary)")
            XCTAssertEqual(report.decodedFrames, pcm.frameCount)
            XCTAssertGreaterThan(report.encodedBytes, 0)
            XCTAssertGreaterThan(report.rawBytes, report.encodedBytes, "Tonal material should compress")
        }
    }

    func testAELCFrameStreamSplitsAndReassembles() throws {
        let pcm = makePCM(frames: 9_000, bitDepth: 24)
        let encoded = try AELCEncoder.encode(pcm, profile: .balanced)
        let stream = try AELCFrameStream(data: encoded.data)
        XCTAssertEqual(stream.info.totalFrames, Int64(pcm.frameCount))
        XCTAssertGreaterThan(stream.frames.count, 1)
        XCTAssertEqual(stream.frames.reduce(0) { $0 + $1.frameCount }, pcm.frameCount)

        let reassembled = try AELCFrameStream.reassemble(
            header: stream.header,
            frames: stream.frames.map(\.data)
        )
        XCTAssertEqual(reassembled, encoded.data)
    }

    func testIncrementalDecoderReadsFedFrames() throws {
        let pcm = makePCM(frames: 512, bitDepth: 16)
        let encoded = try AELCEncoder.encode(pcm)
        let decoder = AELCIncrementalDecoder()
        try decoder.feed(encoded.data.prefix(20))
        XCTAssertEqual(decoder.streamInfo?.channelCount, 2)

        try decoder.feed(encoded.data.dropFirst(20))
        var planes = [[Int32]](repeating: [Int32](repeating: 0, count: 512), count: 2)
        let read = try decoder.read(into: &planes, requestFrames: 512)
        XCTAssertEqual(read, 512)
        XCTAssertEqual(planes, pcm.channels)
    }

    // MARK: WAV

    func testWAVRoundTrip16And24Bit() throws {
        for bitDepth in [16, 24] {
            let pcm = makePCM(frames: 777, bitDepth: bitDepth, seed: UInt64(bitDepth + 7))
            let audio = AEDecodedAudio(
                pcm: pcm,
                provenance: AEFormatInspection.provenance(container: "wav", codec: "LPCM", format: pcm.format, data: Data()),
                kind: .wave,
                metadata: ["title": "Round Trip"]
            )
            let data = try RIFFWaveCodec.encode(audio)
            let decoded = try RIFFWaveCodec.decode(data)
            XCTAssertTrue(decoded.pcm.isBitIdentical(to: pcm), "\(bitDepth)-bit WAV round trip")
            XCTAssertEqual(decoded.metadata["title"], "Round Trip")
            XCTAssertEqual(decoded.provenance.sourceContainer, "wav")
            XCTAssertFalse(decoded.provenance.isLossyOrigin)
        }
    }

    func testWAVSurroundUsesExtensibleHeader() throws {
        let pcm = makePCM(frames: 256, channels: 6, bitDepth: 24)
        let audio = AEDecodedAudio(
            pcm: pcm,
            provenance: AEFormatInspection.provenance(container: "wav", codec: "LPCM", format: pcm.format, data: Data()),
            kind: .wave
        )
        let data = try RIFFWaveCodec.encode(audio)
        XCTAssertNotNil(data.range(of: Data([0xFE, 0xFF])), "fmt tag must be WAVE_FORMAT_EXTENSIBLE")
        let decoded = try RIFFWaveCodec.decode(data)
        XCTAssertEqual(decoded.pcm.format.channelLayout, .surround51)
        XCTAssertTrue(decoded.pcm.isBitIdentical(to: pcm))
    }

    // MARK: AIFF

    func testAIFFRoundTrip24Bit() throws {
        let pcm = makePCM(frames: 641, bitDepth: 24, seed: 99)
        let audio = AEDecodedAudio(
            pcm: pcm,
            provenance: AEFormatInspection.provenance(container: "aiff", codec: "LPCM", format: pcm.format, data: Data()),
            kind: .aiff,
            metadata: ["artist": "Test Artist"]
        )
        let data = try AIFFCodec.encode(audio)
        let decoded = try AIFFCodec.decode(data)
        XCTAssertTrue(decoded.pcm.isBitIdentical(to: pcm))
        XCTAssertEqual(decoded.pcm.format.sampleRate, 44_100, accuracy: 0.5)
        XCTAssertEqual(decoded.metadata["artist"], "Test Artist")
    }

    // MARK: CAF

    func testCAFRoundTrip16And24Bit() throws {
        for bitDepth in [16, 24] {
            let pcm = makePCM(frames: 333, bitDepth: bitDepth, seed: UInt64(bitDepth + 33))
            let audio = AEDecodedAudio(
                pcm: pcm,
                provenance: AEFormatInspection.provenance(container: "caf", codec: "LPCM", format: pcm.format, data: Data()),
                kind: .caf,
                metadata: ["album": "CAF Album"]
            )
            let data = try CAFCodec.encode(audio)
            let decoded = try CAFCodec.decode(data)
            XCTAssertTrue(decoded.pcm.isBitIdentical(to: pcm), "\(bitDepth)-bit CAF round trip")
            XCTAssertEqual(decoded.metadata["album"], "CAF Album")
        }
    }

    // MARK: Conversion pipeline

    func testConvertToContainerIsVerifiedBitExact() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let pcm = makePCM(frames: 3_000, bitDepth: 24, seed: 505)
        let sourceAudio = AEDecodedAudio(
            pcm: pcm,
            provenance: AEFormatInspection.provenance(container: "wav", codec: "LPCM", format: pcm.format, data: Data()),
            kind: .wave,
            metadata: ["title": "Container Test", "artist": "OpenTune"]
        )
        let source = directory.appendingPathComponent("source.wav")
        try RIFFWaveCodec.encode(sourceAudio).write(to: source)

        let destination = directory.appendingPathComponent("out.ae")
        let engine = AEConversionEngine()
        let result = try await engine.convert(
            source: source,
            destination: destination,
            options: AEConversionOptions(target: .audioExperience(profile: .balanced))
        )
        XCTAssertEqual(result.kind, .audioExperience)
        XCTAssertTrue(result.isBitExact, result.diff.summary)
        XCTAssertEqual(result.outputFrames, pcm.frameCount)

        let inspection = try await engine.inspect(destination)
        XCTAssertEqual(inspection.kind, .audioExperience)
        XCTAssertTrue(inspection.isNativeContainer)
        XCTAssertEqual(inspection.frameCount, Int64(pcm.frameCount))
        XCTAssertTrue(inspection.capabilities.decodeAELC)

        let decoded = try await engine.decode(destination)
        XCTAssertTrue(decoded.pcm.isBitIdentical(to: pcm))
        XCTAssertEqual(decoded.metadata["title"], "Container Test")
        XCTAssertEqual(decoded.provenance.sourceContainer, "wav")
        XCTAssertTrue(decoded.provenance.isNativeContainer)
        XCTAssertTrue(decoded.provenance.reencoded)
    }

    func testLossyProvenanceIsPreservedTruthfully() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let pcm = makePCM(frames: 512, bitDepth: 16)
        let sourceAudio = AEDecodedAudio(
            pcm: pcm,
            provenance: AEFormatInspection.provenance(
                container: "wav",
                codec: "LPCM",
                format: pcm.format,
                data: Data()
            ),
            kind: .wave
        )
        let source = directory.appendingPathComponent("source.wav")
        try RIFFWaveCodec.encode(sourceAudio).write(to: source)

        var override = AEFormatInspection.provenance(
            container: "m4a",
            codec: "AAC",
            format: pcm.format,
            data: Data(),
            isLossyOrigin: true,
            bitrateKbps: 256
        )
        override.notes = ["Decoded by the host platform from a lossy stream."]

        let destination = directory.appendingPathComponent("lossy.ae")
        let engine = AEConversionEngine()
        _ = try await engine.convert(
            source: source,
            destination: destination,
            options: AEConversionOptions(
                target: .audioExperience(profile: .balanced),
                provenanceOverride: override
            )
        )
        let decoded = try await engine.decode(destination)
        XCTAssertTrue(decoded.provenance.isLossyOrigin, "A lossy origin must stay labelled lossy")
        XCTAssertEqual(decoded.provenance.sourceCodec, "AAC")
        XCTAssertTrue(decoded.provenance.reencoded)
        XCTAssertTrue(decoded.provenance.notes.contains { $0.contains("lossy") })
        XCTAssertEqual(decoded.provenance.qualityTier, .lossyHigh)
    }

    func testConverterRefusesToOverwriteByDefault() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let pcm = makePCM(frames: 256)
        let source = directory.appendingPathComponent("source.wav")
        try RIFFWaveCodec.encode(AEDecodedAudio(
            pcm: pcm,
            provenance: AEFormatInspection.provenance(container: "wav", codec: "LPCM", format: pcm.format, data: Data()),
            kind: .wave
        )).write(to: source)
        let destination = directory.appendingPathComponent("out.caf")
        let engine = AEConversionEngine()
        _ = try await engine.convert(
            source: source,
            destination: destination,
            options: AEConversionOptions(target: .caf(bitDepth: 24))
        )
        do {
            _ = try await engine.convert(
                source: source,
                destination: destination,
                options: AEConversionOptions(target: .caf(bitDepth: 24))
            )
            XCTFail("Expected the engine to refuse an existing destination")
        } catch let error as AEError {
            XCTAssertEqual(error.code, .ioFailure)
        }
        let overwritten = try await engine.convert(
            source: source,
            destination: destination,
            options: AEConversionOptions(target: .caf(bitDepth: 24), overwrite: true)
        )
        XCTAssertTrue(overwritten.isBitExact)
    }

    func testConvertRefusesSourceAsDestination() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pcm = makePCM(frames: 64)
        let source = directory.appendingPathComponent("source.wav")
        try RIFFWaveCodec.encode(AEDecodedAudio(
            pcm: pcm,
            provenance: AEFormatInspection.provenance(container: "wav", codec: "LPCM", format: pcm.format, data: Data()),
            kind: .wave
        )).write(to: source)
        let engine = AEConversionEngine()
        do {
            _ = try await engine.convert(
                source: source,
                destination: source,
                options: AEConversionOptions(target: .wave(bitDepth: 16), overwrite: true)
            )
            XCTFail("Expected refusal to overwrite the source")
        } catch let error as AEError {
            XCTAssertEqual(error.code, .invalidArgument)
        }
    }

    func testCancelledConversionStopsBeforeWork() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pcm = makePCM(frames: 128)
        let source = directory.appendingPathComponent("source.wav")
        try RIFFWaveCodec.encode(AEDecodedAudio(
            pcm: pcm,
            provenance: AEFormatInspection.provenance(container: "wav", codec: "LPCM", format: pcm.format, data: Data()),
            kind: .wave
        )).write(to: source)
        let destination = directory.appendingPathComponent("cancelled.ae")
        let engine = AEConversionEngine()

        let outcome = await Task<AEError?, Never> {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try await engine.convert(
                    source: source,
                    destination: destination,
                    options: AEConversionOptions()
                )
                return nil
            } catch let error as AEError {
                return error
            } catch {
                return AEError(code: .internalFailure, message: "unexpected error")
            }
        }.value
        XCTAssertEqual(outcome?.code, .cancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    // MARK: Integrity

    func testPCMDiffDetectsSingleAlteredSample() {
        let pcm = makePCM(frames: 64)
        var altered = pcm.channels
        altered[1][7] = altered[1][7] &+ 1
        let changed = AEIntegerPCM(format: pcm.format, channels: altered)
        let diff = PCMDiffAnalyzer.compare(pcm, changed)
        XCTAssertFalse(diff.isBitIdentical)
        XCTAssertEqual(diff.maximumAbsoluteDelta, 1)
        XCTAssertEqual(diff.firstDifferingFrame, 7)
        XCTAssertEqual(diff.firstDifferingChannel, 1)
        XCTAssertEqual(diff.differingSampleCount, 1)
        XCTAssertNotNil(diff.snrDB)
    }

    func testContainerCorruptionIsDetected() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let pcm = makePCM(frames: 4_000)
        let source = directory.appendingPathComponent("source.wav")
        try RIFFWaveCodec.encode(AEDecodedAudio(
            pcm: pcm,
            provenance: AEFormatInspection.provenance(container: "wav", codec: "LPCM", format: pcm.format, data: Data()),
            kind: .wave
        )).write(to: source)
        let destination = directory.appendingPathComponent("verify.ae")
        let engine = AEConversionEngine()
        _ = try await engine.convert(
            source: source,
            destination: destination,
            options: AEConversionOptions()
        )

        var data = try Data(contentsOf: destination)
        let marker = try XCTUnwrap(data.range(of: Data("MDAT".utf8)))
        let index = marker.lowerBound + 40
        XCTAssertLessThan(index, data.count)
        data[index] ^= 0x5A
        let corrupted = directory.appendingPathComponent("corrupted.ae")
        try data.write(to: corrupted)
        XCTAssertThrowsError(try AEContainerReader(data: data))
    }

    func testContainerVerificationReportsHonestly() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pcm = makePCM(frames: 1_000)
        let source = directory.appendingPathComponent("source.wav")
        try RIFFWaveCodec.encode(AEDecodedAudio(
            pcm: pcm,
            provenance: AEFormatInspection.provenance(container: "wav", codec: "LPCM", format: pcm.format, data: Data()),
            kind: .wave
        )).write(to: source)
        let destination = directory.appendingPathComponent("verify.ae")
        _ = try await AEConversionEngine().convert(
            source: source,
            destination: destination,
            options: AEConversionOptions(includesMerkleIntegrity: true)
        )
        let service = AECodecService()
        let verification = try await service.verify(destination)
        XCTAssertTrue(verification.isBitstreamValid)
        XCTAssertTrue(verification.isMerkleVerified)
        XCTAssertTrue(verification.isFullyVerified)
        XCTAssertEqual(verification.decodedFrameCount, pcm.frameCount)
        XCTAssertFalse(verification.isEverLossy)
    }

    // MARK: Detection and honest limits

    func testDetectionUsesMagicBytes() throws {
        XCTAssertEqual(CompatibilityCodecRegistry.detect(data: Data("RIFFxxxxWAVEfmt ".utf8)), .wave)
        XCTAssertEqual(CompatibilityCodecRegistry.detect(data: Data("FORMxxxxAIFF".utf8)), .aiff)
        XCTAssertEqual(CompatibilityCodecRegistry.detect(data: Data("caff\u{0}\u{1}\u{0}\u{0}".utf8)), .caf)
        XCTAssertEqual(CompatibilityCodecRegistry.detect(data: Data("fLaC\u{0}\u{0}\u{0}\u{22}".utf8)), .flac)
        XCTAssertEqual(
            CompatibilityCodecRegistry.detect(data: Data([0x41, 0x45, 0x42, 0x46, 0x0D, 0x0A, 0x1A, 0x0A])),
            .audioExperience
        )
    }

    func testFLACClaimsRealDecodeSupport() {
        XCTAssertTrue(AECodecCapabilities.current.decodeFLAC)
        XCTAssertTrue(AEAudioFileKind.flac.hasNativeDecoder)
        XCTAssertTrue(AppleLosslessDecoder.isAvailable)
        XCTAssertNil(CompatibilityCodecRegistry.limitation(for: .flac))
    }

    func testTruncatedContainerFailsCleanly() throws {
        let pcm = makePCM(frames: 128)
        let encoded = try AELCEncoder.encode(pcm)
        XCTAssertThrowsError(try AELCDecoder.decode(encoded.data.prefix(19)))
    }
}
