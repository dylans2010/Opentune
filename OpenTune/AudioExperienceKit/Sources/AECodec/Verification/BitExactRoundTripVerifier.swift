import Foundation
import AEFoundation
import AEFormat

/// The result of a full encode → container → decode verification.
public struct AERoundTripReport: Codable, Sendable, Hashable {
    public var sourceFrames: Int
    public var decodedFrames: Int
    public var channelCount: Int
    public var bitDepth: Int
    public var diff: AEPCMDiff
    public var encodedBytes: Int
    public var rawBytes: Int
    public var compressionRatio: Double

    public init(
        sourceFrames: Int,
        decodedFrames: Int,
        channelCount: Int,
        bitDepth: Int,
        diff: AEPCMDiff,
        encodedBytes: Int,
        rawBytes: Int
    ) {
        self.sourceFrames = sourceFrames
        self.decodedFrames = decodedFrames
        self.channelCount = channelCount
        self.bitDepth = bitDepth
        self.diff = diff
        self.encodedBytes = encodedBytes
        self.rawBytes = rawBytes
        self.compressionRatio = rawBytes > 0 ? Double(rawBytes) / Double(max(1, encodedBytes)) : 0
    }

    public var isBitExact: Bool { diff.isBitIdentical && decodedFrames == sourceFrames }
}

/// Proves that AELC is bit-exact for a given buffer rather than assuming it.
public enum BitExactRoundTripVerifier {

    /// Encodes and decodes in memory and compares the result sample for sample.
    public static func verify(
        _ pcm: AEIntegerPCM,
        profile: AELCProfile = .balanced
    ) throws(AEError) -> AERoundTripReport {
        let encoded = try AELCEncoder.encode(pcm, profile: profile)
        let decoded = try AELCDecoder.decode(
            encoded.data,
            channelLayout: pcm.format.channelLayout,
            sampleRate: pcm.format.sampleRate
        ).pcm
        let diff = PCMDiffAnalyzer.compare(pcm, decoded)
        let rawBytes = pcm.frameCount * pcm.format.channelCount * (pcm.format.sampleFormat.bitDepth / 8)
        return AERoundTripReport(
            sourceFrames: pcm.frameCount,
            decodedFrames: decoded.frameCount,
            channelCount: pcm.format.channelCount,
            bitDepth: pcm.format.sampleFormat.bitDepth,
            diff: diff,
            encodedBytes: encoded.data.count,
            rawBytes: rawBytes
        )
    }

    /// Verifies that a native container decodes back to the PCM that produced it.
    public static func verifyContainer(
        _ data: Data,
        against source: AEIntegerPCM
    ) throws(AEError) -> AERoundTripReport {
        let reader = try AEContainerReader(data: data)
        guard let stream = reader.streams.first(where: { $0.format.codec.uppercased() == "AELC" })
            ?? reader.streams.first
        else {
            throw .malformed("Container declares no audio streams.")
        }
        let packets = reader.packets(forStream: stream.streamID).map(\.data)
        let bitstream = AELCFrameStream.concatenate(packets)
        let decoded = try AELCDecoder.decode(
            bitstream,
            channelLayout: stream.format.channelLayout,
            sampleRate: stream.format.sampleRate
        ).pcm
        let diff = PCMDiffAnalyzer.compare(source, decoded)
        let rawBytes = source.frameCount * source.format.channelCount * (source.format.sampleFormat.bitDepth / 8)
        return AERoundTripReport(
            sourceFrames: source.frameCount,
            decodedFrames: decoded.frameCount,
            channelCount: source.format.channelCount,
            bitDepth: source.format.sampleFormat.bitDepth,
            diff: diff,
            encodedBytes: data.count,
            rawBytes: rawBytes
        )
    }
}
