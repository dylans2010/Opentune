import Foundation
import AEFoundation

/// One frame of an AELC stream, located inside the encoded bytes.
///
/// AELC frames are self-synchronizing (`0xFFF8`) and carry their own byte length, sample position
/// and frame count, which lets the container split a bitstream into independently addressable
/// packets without re-encoding anything.
public struct AELCFrame: Sendable, Hashable, Identifiable {
    public var index: Int
    public var firstFrame: Int64
    public var frameCount: Int
    public var byteOffset: Int
    public var byteLength: Int
    public var data: Data

    public var id: Int { index }

    public init(index: Int, firstFrame: Int64, frameCount: Int, byteOffset: Int, byteLength: Int, data: Data) {
        self.index = index
        self.firstFrame = firstFrame
        self.frameCount = frameCount
        self.byteOffset = byteOffset
        self.byteLength = byteLength
        self.data = data
    }
}

/// A parsed AELC stream: the decoder header plus every self-contained frame.
public struct AELCFrameStream: Sendable {
    public static let streamHeaderByteCount = 20
    public static let frameFixedByteCount = 22

    public var info: AELCStreamInfo
    public var header: Data
    public var frames: [AELCFrame]
    public var data: Data

    public init(data: Data) throws(AEError) {
        guard data.count >= Self.streamHeaderByteCount else {
            throw .malformed("AELC stream is shorter than its header.")
        }
        let info = try AELCEncoder.inspect(data)
        self.data = data
        self.info = info
        let header = data.prefix(Self.streamHeaderByteCount)
        self.header = Data(header)

        var frames: [AELCFrame] = []
        var offset = Self.streamHeaderByteCount
        var expectedIndex = 0
        var expectedFrame: Int64 = 0
        while offset < data.count {
            guard data.count - offset >= Self.frameFixedByteCount + 4 else {
                throw .malformed("Trailing bytes do not form a complete AELC frame.")
            }
            let base = data.startIndex + offset
            guard data[base] == 0xFF, data[base + 1] == 0xF8 else {
                throw .malformed("Lost AELC frame sync at byte \(offset).")
            }
            let frameBytes = UInt32(data[base + 2])
                | UInt32(data[base + 3]) << 8
                | UInt32(data[base + 4]) << 16
                | UInt32(data[base + 5]) << 24
            let sequence = UInt32(data[base + 6])
                | UInt32(data[base + 7]) << 8
                | UInt32(data[base + 8]) << 16
                | UInt32(data[base + 9]) << 24
            let firstFrame = Int64(
                UInt32(data[base + 10])
                    | UInt32(data[base + 11]) << 8
                    | UInt32(data[base + 12]) << 16
                    | UInt32(data[base + 13]) << 24
            )
            let frameCount = Int(
                UInt32(data[base + 14])
                    | UInt32(data[base + 15]) << 8
                    | UInt32(data[base + 16]) << 16
                    | UInt32(data[base + 17]) << 24
            )
            let totalLength = Int(frameBytes) + 6
            guard totalLength >= Self.frameFixedByteCount + 4,
                  totalLength <= data.count - offset
            else {
                throw .malformed("AELC frame at byte \(offset) exceeds the stream.")
            }
            guard Int(sequence) == expectedIndex, firstFrame == expectedFrame else {
                throw .malformed("AELC frame sequence is discontinuous at byte \(offset).")
            }
            let frameData = data.subdata(in: base..<(base + totalLength))
            frames.append(AELCFrame(
                index: expectedIndex,
                firstFrame: firstFrame,
                frameCount: frameCount,
                byteOffset: offset,
                byteLength: totalLength,
                data: frameData
            ))
            expectedIndex += 1
            expectedFrame += Int64(frameCount)
            offset += totalLength
        }

        guard expectedFrame == info.totalFrames else {
            throw AEError(
                code: .integrityFailure,
                message: "AELC frames cover \(expectedFrame) samples but the header declares \(info.totalFrames)."
            )
        }
        self.frames = frames
    }

    /// Reassembles a bitstream from a header packet and its frame packets, in order.
    public static func reassemble(header: Data, frames: [Data]) throws(AEError) -> Data {
        guard header.count == streamHeaderByteCount else {
            throw .malformed("AELC header packet has the wrong size.")
        }
        var combined = Data(capacity: header.count + frames.reduce(0) { $0 + $1.count })
        combined.append(header)
        for frame in frames { combined.append(frame) }
        _ = try AELCFrameStream(data: combined)
        return combined
    }

    /// Concatenates container packets back into one AELC bitstream.
    public static func concatenate(_ packets: [Data]) -> Data {
        var combined = Data(capacity: packets.reduce(0) { $0 + $1.count })
        for packet in packets { combined.append(packet) }
        return combined
    }
}
