import XCTest
import Foundation
import AEFoundation
@testable import AECodec

/// Decodes FLAC files produced by ffmpeg's reference encoder and compares every sample against the
/// uncompressed WAV that was encoded, which is the only meaningful bit-exactness proof.
final class FLACDecoderTests: XCTestCase {
    private func fixture(_ name: String, _ ext: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext)
            ?? Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures")
        else {
            throw XCTSkip("Missing \(name).\(ext) fixture")
        }
        return url
    }

    func test16BitDecodeIsBitExact() async throws {
        let flacURL = try fixture("tone16", "flac")
        let wavURL = try fixture("tone16", "wav")
        let service = AECodecService()
        let flac = try await service.decode(flacURL)
        let wav = try await service.decode(wavURL)
        XCTAssertEqual(flac.kind, .flac)
        XCTAssertEqual(flac.pcm.format.sampleRate, 44_100)
        XCTAssertEqual(flac.pcm.format.sampleFormat, .int16)
        XCTAssertEqual(flac.pcm.frameCount, wav.pcm.frameCount)
        XCTAssertEqual(flac.pcm.channels, wav.pcm.channels)
    }

    func test24BitDecodeIsBitExact() async throws {
        let flacURL = try fixture("tone24", "flac")
        let wavURL = try fixture("tone24", "wav")
        let service = AECodecService()
        let flac = try await service.decode(flacURL)
        let wav = try await service.decode(wavURL)
        XCTAssertEqual(flac.pcm.format.sampleFormat, .int24)
        XCTAssertEqual(flac.pcm.frameCount, wav.pcm.frameCount)
        XCTAssertEqual(flac.pcm.channels, wav.pcm.channels)
        for channel in 0..<min(flac.pcm.channels.count, wav.pcm.channels.count) {
            XCTAssertEqual(flac.pcm.channels[channel], wav.pcm.channels[channel], "channel \(channel)")
        }
    }

    func testALACDecodeIsBitExact() async throws {
        let alacURL = try fixture("tone16", "m4a")
        let wavURL = try fixture("tone16", "wav")
        let service = AECodecService()
        let alac = try await service.decode(alacURL)
        let wav = try await service.decode(wavURL)
        XCTAssertEqual(alac.kind, .mpeg4Audio)
        XCTAssertEqual(alac.format.codec, "ALAC")
        XCTAssertEqual(alac.pcm.frameCount, wav.pcm.frameCount)
        XCTAssertEqual(alac.pcm.channels, wav.pcm.channels)
        for channel in 0..<min(alac.pcm.channels.count, wav.pcm.channels.count) {
            XCTAssertEqual(alac.pcm.channels[channel], wav.pcm.channels[channel], "ALAC channel \(channel)")
        }
    }

    func testInspectReportsFLACMetadata() async throws {
        let url = try fixture("tone16", "flac")
        let report = try await AECodecService().inspect(url)
        XCTAssertEqual(report.kind, .flac)
        XCTAssertEqual(report.format?.codec, "FLAC")
        XCTAssertEqual(report.format?.sampleRate, 44_100)
        XCTAssertEqual(report.format?.channelCount, 2)
        XCTAssertEqual(report.provenance?.sourceCodec, "FLAC")
    }
}
