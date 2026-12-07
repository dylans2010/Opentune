import Foundation
import AEFoundation

/// Encoder effort and compression profile for AELC v1.
public enum AELCProfile: Int32, Codable, Sendable, CaseIterable, Hashable {
    /// Small blocks, fast decode. Suitable for live playback on constrained hardware.
    case fast = 0
    /// 4096-sample blocks, LPC up to order 32. The general-purpose default.
    case balanced = 1
    /// 8192-sample blocks plus the integer NLMS second stage and the rANS entropy backend.
    case archival = 2

    public var displayName: String {
        switch self {
        case .fast: "Fast"
        case .balanced: "Balanced"
        case .archival: "Archival"
        }
    }

    public var usesAdaptiveEntropyCoder: Bool { self == .archival }
}

/// Metadata reported by the AELC stream header.
public struct AELCStreamInfo: Codable, Sendable, Hashable {
    public var channelCount: Int
    public var bitDepth: Int
    public var totalFrames: Int64
    public var profile: AELCProfile
    public var streamCRC32C: UInt32

    public init(channelCount: Int, bitDepth: Int, totalFrames: Int64, profile: AELCProfile, streamCRC32C: UInt32) {
        self.channelCount = channelCount
        self.bitDepth = bitDepth
        self.totalFrames = totalFrames
        self.profile = profile
        self.streamCRC32C = streamCRC32C
    }

    public var sampleFormat: AESampleFormat {
        switch bitDepth {
        case 16: .int16
        case 24: .int24
        default: .int32
        }
    }
}

/// A complete encoded AELC bitstream.
public struct AELCEncodedStream: Sendable {
    public var data: Data
    public var info: AELCStreamInfo

    public init(data: Data, info: AELCStreamInfo) {
        self.data = data
        self.info = info
    }

    public var byteCount: Int { data.count }
}

// MARK: - Status mapping

enum AELCStatus {
    static func throwIfNeeded(_ code: Int32, operation: String) throws(AEError) {
        switch code {
        case 0:
            return
        case -1:
            throw AEError(code: .invalidArgument, message: "AELC \(operation): invalid argument.")
        case -2:
            throw AEError(code: .malformedContainer, message: "AELC \(operation): truncated bitstream.")
        case -3:
            throw AEError(code: .integrityFailure, message: "AELC \(operation): corrupt bitstream.")
        case -4:
            throw AEError(code: .unsupportedFormat, message: "AELC \(operation): unsupported PCM width.")
        case -5:
            throw AEError(code: .limitExceeded, message: "AELC \(operation): out of memory.")
        default:
            throw AEError(code: .invalidState, message: "AELC \(operation): unexpected state (\(code)).")
        }
    }
}

// MARK: - Plane binding

/// A single contiguous channel-major sample buffer used to hand stable per-channel pointers to the
/// C codec without any pointer escaping or exclusive-access conflicts.
struct AEPlanarBuffer {
    var samples: [Int32]
    let channelCount: Int
    let frameCount: Int

    init(planes: [[Int32]]) {
        channelCount = planes.count
        frameCount = planes.first?.count ?? 0
        samples = []
        samples.reserveCapacity(channelCount * frameCount)
        for plane in planes { samples.append(contentsOf: plane) }
    }

    init(channelCount: Int, frameCount: Int) {
        self.channelCount = channelCount
        self.frameCount = frameCount
        samples = [Int32](repeating: 0, count: channelCount * frameCount)
    }

    func withReadOnlyPointers<R>(_ body: ([UnsafePointer<Int32>?]) -> R) -> R {
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return body([]) }
            var pointers = [UnsafePointer<Int32>?]()
            pointers.reserveCapacity(channelCount)
            for channel in 0..<channelCount {
                pointers.append(base.advanced(by: channel * frameCount))
            }
            return pointers.withUnsafeBufferPointer { body(Array($0)) }
        }
    }

    mutating func withMutablePointers<R>(_ body: ([UnsafeMutablePointer<Int32>?]) -> R) -> R {
        samples.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return body([]) }
            var pointers = [UnsafeMutablePointer<Int32>?]()
            pointers.reserveCapacity(channelCount)
            for channel in 0..<channelCount {
                pointers.append(base.advanced(by: channel * frameCount))
            }
            return pointers.withUnsafeBufferPointer { body(Array($0)) }
        }
    }

    func planes() -> [[Int32]] {
        var output: [[Int32]] = []
        output.reserveCapacity(channelCount)
        for channel in 0..<channelCount {
            let start = channel * frameCount
            output.append(Array(samples[start..<(start + frameCount)]))
        }
        return output
    }
}

