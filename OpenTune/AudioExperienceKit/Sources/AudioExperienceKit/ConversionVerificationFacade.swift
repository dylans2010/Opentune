import Foundation

import AECodec

public extension AudioExperience {

    /// Converts a source to a native `.ae` container or a PCM file, verifying the output before
    /// the atomic move. The source is never overwritten.
    @discardableResult
    func convert(
        source: URL,
        destination: URL,
        options: AEConversionOptions = AEConversionOptions(),
        progress: (@Sendable (AEProgressUpdate) -> Void)? = nil
    ) async throws(AEError) -> AEConversionResult {
        try await converter.convert(source: source, destination: destination, options: options, progress: progress)
    }

    /// Checks that a container's chunks, CRCs and Merkle tree are intact.
    func verifyContainer(at url: URL) async throws(AEError) -> AEContainerVerification {
        let service = AECodecService()
        return try await service.verify(url)
    }

    /// Decodes a native container to integer PCM.
    func decodeContainer(at url: URL) async throws(AEError) -> AEDecodedAudio {
        try await converter.decode(url)
    }

    /// Human-readable summary of a source, safe for diagnostics (no absolute paths).
    func describeSource(at url: URL) async throws(AEError) -> String {
        let report = try await converter.inspect(url)
        var lines: [String] = []
        lines.append("File: \(report.name)")
        lines.append("Kind: \(report.kind.displayName)")
        if let format = report.format {
            lines.append(
                "Format: \(format.codec) · \(Int(format.sampleRate)) Hz · "
                    + "\(format.sampleFormat.displayName) · \(format.channelCount) ch"
            )
        }
        if let provenance = report.provenance {
            lines.append(
                "Provenance: \(provenance.qualityTier.displayName) · "
                    + "lossy origin: \(provenance.isLossyOrigin ? "yes" : "no")"
            )
        }
        lines.append("Duration: \(String(format: "%.2f", report.durationSeconds)) s")
        lines.append("Streams: \(report.streamCount) · stems: \(report.stemCount) · objects: \(report.objectCount)")
        for warning in report.warnings { lines.append("Warning: \(warning)") }
        return lines.joined(separator: "\n")
    }
}
