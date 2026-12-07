import Foundation
import AEFoundation
import AEFormat

/// Integrity report for one native container.
public struct AEContainerVerification: Codable, Sendable, Hashable {
    public var streamCount: Int
    public var masterFrameCount: Int
    public var decodedFrameCount: Int
    public var isBitstreamValid: Bool
    public var isMerkleVerified: Bool
    public var isEverLossy: Bool
    public var provenance: AESourceProvenance?
    public var warnings: [String]

    public init(
        streamCount: Int,
        masterFrameCount: Int,
        decodedFrameCount: Int,
        isBitstreamValid: Bool,
        isMerkleVerified: Bool,
        isEverLossy: Bool,
        provenance: AESourceProvenance?,
        warnings: [String] = []
    ) {
        self.streamCount = streamCount
        self.masterFrameCount = masterFrameCount
        self.decodedFrameCount = decodedFrameCount
        self.isBitstreamValid = isBitstreamValid
        self.isMerkleVerified = isMerkleVerified
        self.isEverLossy = isEverLossy
        self.provenance = provenance
        self.warnings = warnings
    }

    public var isFullyVerified: Bool {
        isBitstreamValid && isMerkleVerified && decodedFrameCount == masterFrameCount
    }
}

/// Small async entry point over the codec tier.
public actor AECodecService {
    private let engine = AEConversionEngine()

    public init() {}

    public func inspect(_ url: URL) async throws(AEError) -> AESourceInspectionReport {
        try await engine.inspect(url)
    }

    public func decode(_ url: URL) async throws(AEError) -> AEDecodedAudio {
        try await engine.decode(url)
    }

    public func encode(
        _ pcm: AEIntegerPCM,
        profile: AELCProfile = .balanced
    ) throws(AEError) -> AELCEncodedStream {
        try AELCEncoder.encode(pcm, profile: profile)
    }

    public func decodeBitstream(
        _ data: Data,
        channelLayout: AEChannelLayout? = nil,
        sampleRate: Double = 44_100
    ) throws(AEError) -> (pcm: AEIntegerPCM, info: AELCStreamInfo) {
        try AELCDecoder.decode(data, channelLayout: channelLayout, sampleRate: sampleRate)
    }

    public func convert(
        source: URL,
        destination: URL,
        options: AEConversionOptions = AEConversionOptions()
    ) async throws(AEError) -> AEConversionResult {
        try await engine.convert(source: source, destination: destination, options: options)
    }

    public nonisolated func convertStream(
        source: URL,
        destination: URL,
        options: AEConversionOptions = AEConversionOptions()
    ) -> AsyncThrowingStream<AEProgressUpdate, any Error> {
        engine.convertStream(source: source, destination: destination, options: options)
    }

    /// Verifies a native container without knowing its source PCM: frame structure, AELC CRC,
    /// decoder output length and Merkle tree.
    public func verify(_ url: URL) throws(AEError) -> AEContainerVerification {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw .io("Unable to read the container.", url: url)
        }
        guard CompatibilityCodecRegistry.detect(data: data, url: url) == .audioExperience else {
            throw .unsupported("This is not an Audio Experience container.")
        }
        let reader = try AEContainerReader(data: data)
        guard let stream = reader.streams.first(where: { $0.role == .master }) ?? reader.streams.first else {
            throw .malformed("The container declares no streams.")
        }
        let packets = reader.packets(forStream: stream.streamID)
        let bitstream = AELCFrameStream.concatenate(packets.map(\.data))
        var decodedFrames: Int64 = 0
        var bitstreamValid = false
        if stream.format.codec.uppercased() == "AELC", !bitstream.isEmpty {
            _ = try AELCFrameStream(data: bitstream)
            let decoded = try AELCDecoder.decode(
                bitstream,
                channelLayout: stream.format.channelLayout,
                sampleRate: stream.format.sampleRate
            )
            decodedFrames = Int64(decoded.pcm.frameCount)
            bitstreamValid = true
        }
        return AEContainerVerification(
            streamCount: reader.streams.count,
            masterFrameCount: Int(clamping: stream.frameCount),
            decodedFrameCount: Int(clamping: decodedFrames),
            isBitstreamValid: bitstreamValid,
            isMerkleVerified: reader.contents.merkleVerified,
            isEverLossy: reader.contents.isEverLossy,
            provenance: reader.contents.provenance,
            warnings: reader.contents.isEverLossy ? ["Source audio originated from a lossy encode."] : []
        )
    }

    /// Bit-exact verification of a native container against the PCM that produced it.
    public func verify(
        containerAt url: URL,
        against source: AEIntegerPCM
    ) throws(AEError) -> AERoundTripReport {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw .io("Unable to read the container.", url: url)
        }
        return try BitExactRoundTripVerifier.verifyContainer(data, against: source)
    }
}
