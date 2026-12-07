import Foundation
import AEFoundation

// MARK: - Residual

/// The exact difference between an authoritative master and the sum of its stems.
///
/// The residual is stored in 64-bit integers so it can be subtracted from any 32-bit stem sum
/// without overflow. A zero residual means `sum(stems) == master` sample for sample.
public struct AEMasterResidual: Codable, Sendable, Hashable {
    public var channels: [[Int64]]
    public var frameCount: Int

    public init(channels: [[Int64]], frameCount: Int) {
        self.channels = channels
        self.frameCount = frameCount
    }

    public var isZero: Bool {
        channels.allSatisfy { $0.allSatisfy { $0 == 0 } }
    }
}

// MARK: - Controller

/// Computes and applies the mastering residual.
///
/// Never assume that summing stems reproduces the mastering bus. If a residual chunk is present,
/// `stems + residual` is exactly the master; if it is absent the honest answer is
/// `bitExact == false`.
public enum AEMasterResidualController {

    /// `residual = master - Σ stems` in exact 64-bit arithmetic.
    public static func residual(master: AEIntegerPCM, stems: [AEIntegerPCM]) throws(AEError) -> AEMasterResidual {
        let frameCount = master.frameCount
        let channelCount = master.channels.count
        guard !stems.isEmpty else {
            throw AEError(code: .invalidArgument, message: "A residual needs at least one stem.")
        }
        guard stems.allSatisfy({ $0.frameCount == frameCount && $0.channels.count == channelCount }) else {
            throw AEError(
                code: .invalidArgument,
                message: "Residual stems must match the master's length and channel count."
            )
        }
        var channels = master.channels.map { channel in channel.map(Int64.init) }
        for stem in stems {
            for channel in 0..<channelCount {
                for frame in 0..<frameCount {
                    channels[channel][frame] -= Int64(stem.channels[channel][frame])
                }
            }
        }
        return AEMasterResidual(channels: channels, frameCount: frameCount)
    }

    /// Reconstructs the master by summing stems and adding the residual.
    ///
    /// Returns `nil` when the sum falls outside the integer range of `master`'s format, because in
    /// that case the reconstruction cannot be bit-exact.
    public static func reconstruct(
        masterFormat: AEAudioFormat,
        stems: [AEIntegerPCM],
        residual: AEMasterResidual?
    ) -> AEIntegerPCM? {
        guard let first = stems.first else { return nil }
        let frameCount = first.frameCount
        let channelCount = first.channels.count
        guard stems.allSatisfy({ $0.frameCount == frameCount && $0.channels.count == channelCount }) else {
            return nil
        }
        if let residual, residual.frameCount != frameCount || residual.channels.count != channelCount {
            return nil
        }
        let range = masterFormat.sampleFormat.integerRange
        var channels = [[Int32]](repeating: [Int32](repeating: 0, count: frameCount), count: channelCount)
        for channel in 0..<channelCount {
            for frame in 0..<frameCount {
                var value: Int64 = 0
                for stem in stems { value += Int64(stem.channels[channel][frame]) }
                if let residual { value += residual.channels[channel][frame] }
                guard value >= range.lowerBound, value <= range.upperBound else { return nil }
                channels[channel][frame] = Int32(value)
            }
        }
        return AEIntegerPCM(format: masterFormat, channels: channels)
    }

    /// True only when the reconstruction equals the master bit for bit.
    public static func isBitExact(master: AEIntegerPCM, stems: [AEIntegerPCM], residual: AEMasterResidual?) -> Bool {
        guard let reconstructed = reconstruct(masterFormat: master.format, stems: stems, residual: residual) else {
            return false
        }
        return reconstructed.isBitIdentical(to: master)
    }

    /// Computes a residual and immediately verifies it round-trips bit-exactly.
    public static func verifiedResidual(
        master: AEIntegerPCM,
        stems: [AEIntegerPCM]
    ) throws(AEError) -> (residual: AEMasterResidual, bitExact: Bool) {
        let residual = try residual(master: master, stems: stems)
        return (residual, isBitExact(master: master, stems: stems, residual: residual))
    }
}
