import Foundation

// MARK: - Integer PCM

/// Planar integer PCM at the bit depth declared by `format`.
///
/// Samples are right-aligned in `Int32`; unused high bits must be zero (or sign extension of the
/// valid payload) and are masked during verification.
public struct AEIntegerPCM: Sendable, Hashable {
    public var format: AEAudioFormat
    public var channels: [[Int32]]

    public init(format: AEAudioFormat, channels: [[Int32]]) {
        self.format = format
        self.channels = channels
    }

    /// Validated initializer: channel count and plane lengths must agree with the format.
    public static func validated(
        format: AEAudioFormat,
        channels: [[Int32]]
    ) -> AEIntegerPCM? {
        guard format.isValid, channels.count == format.channelCount else { return nil }
        let frames = channels.first?.count ?? 0
        guard channels.allSatisfy({ $0.count == frames }) else { return nil }
        return AEIntegerPCM(format: format, channels: channels)
    }

    public var frameCount: Int { channels.first?.count ?? 0 }
    public var isEmpty: Bool { frameCount == 0 }

    public var bitDepth: Int { format.sampleFormat.bitDepth }

    public var mask: Int64 {
        switch format.sampleFormat {
        case .int16: 0xFFFF
        case .int24: 0xFF_FFFF
        case .int32, .float32: 0xFFFF_FFFF
        }
    }

    /// Normalized float planes in [-1, 1).
    public func floats() -> AEFloatPCM {
        let scale = 1.0 / Double(Int64(1) << (bitDepth - 1))
        let planes = channels.map { channel in channel.map { Float(Double($0) * scale) } }
        return AEFloatPCM(format: format, channels: planes)
    }

    /// Converts to a new sample format, clipping instead of wrapping.
    public func converted(to newFormat: AESampleFormat) -> AEIntegerPCM {
        guard newFormat != format.sampleFormat else { return self }
        let sourceScale = Double(Int64(1) << (bitDepth - 1))
        let targetScale = Double(Int64(1) << (newFormat.bitDepth - 1))
        let range = newFormat.integerRange
        let planes = channels.map { channel in
            channel.map { sample -> Int32 in
                let scaled = (Double(sample) / sourceScale) * targetScale
                let rounded = Int64(scaled.rounded())
                return Int32(min(max(rounded, range.lowerBound), range.upperBound))
            }
        }
        var result = format
        result.sampleFormat = newFormat
        return AEIntegerPCM(format: result, channels: planes)
    }

    public func truncated(frames: Int) -> AEIntegerPCM {
        guard frames >= 0, frames < frameCount else { return self }
        return AEIntegerPCM(format: format, channels: channels.map { Array($0.prefix(frames)) })
    }

    public func appended(_ other: AEIntegerPCM) -> AEIntegerPCM {
        guard other.channels.count == channels.count else { return self }
        let merged = zip(channels, other.channels).map { $0 + $1 }
        return AEIntegerPCM(format: format, channels: merged)
    }

    public func channel(_ index: Int) -> [Int32] {
        guard channels.indices.contains(index) else { return [] }
        return channels[index]
    }

    public func sample(frame: Int, channel: Int) -> Int32? {
        guard channels.indices.contains(channel), channels[channel].indices.contains(frame) else { return nil }
        return channels[channel][frame]
    }

    /// True when every plane matches sample for sample.
    public func isBitIdentical(to other: AEIntegerPCM) -> Bool {
        guard format.sampleFormat == other.format.sampleFormat,
              format.sampleRate == other.format.sampleRate,
              channels.count == other.channels.count
        else { return false }
        return channels == other.channels
    }

    /// Largest absolute sample difference, used by verification tooling.
    public func maximumDifference(from other: AEIntegerPCM) -> Int64 {
        let count = min(channels.count, other.channels.count)
        var maximum: Int64 = 0
        for channel in 0..<count {
            let a = channels[channel]
            let b = other.channels[channel]
            for index in 0..<min(a.count, b.count) {
                maximum = max(maximum, abs(Int64(a[index]) - Int64(b[index])))
            }
        }
        return maximum
    }
}

// MARK: - Floating point PCM

/// Planar floating point PCM. Values are nominally in [-1, 1]; they are not clamped by storage.
public struct AEFloatPCM: Sendable {
    public var format: AEAudioFormat
    public var channels: [[Float]]

    public init(format: AEAudioFormat, channels: [[Float]]) {
        self.format = format
        self.channels = channels
    }

    public var frameCount: Int { channels.first?.count ?? 0 }
    public var channelCount: Int { channels.count }

    public func maxAbsAmplitude() -> Float {
        var maximum: Float = 0
        for plane in channels {
            for sample in plane { maximum = max(maximum, abs(sample)) }
        }
        return maximum
    }

    /// Planar double buffers used by the 64-bit internal DSP path.
    public func doubles() -> [[Double]] {
        channels.map { $0.map(Double.init) }
    }

    public static func silence(format: AEAudioFormat, frames: Int) -> AEFloatPCM {
        AEFloatPCM(
            format: format,
            channels: Array(repeating: Array(repeating: 0, count: max(0, frames)), count: format.channelCount)
        )
    }
}

// MARK: - Conversions

extension AEIntegerPCM {
    /// Quantizes float PCM with TPDF dither when reducing bit depth.
    public static func quantize(
        _ source: AEFloatPCM,
        to format: AEAudioFormat,
        dither: Bool = true,
        seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    ) -> AEIntegerPCM {
        let depth = format.sampleFormat.bitDepth
        let scale = Double(Int64(1) << (depth - 1))
        let range = format.sampleFormat.integerRange
        let sourceDepth = source.format.sampleFormat.bitDepth
        let shouldDither = dither && format.sampleFormat.isInteger && sourceDepth > depth
        var rng = AEXorShift64(seed: seed)
        let planes = source.channels.map { channel in
            channel.map { sample -> Int32 in
                var value = Double(sample) * scale
                if shouldDither {
                    let a = Double(rng.nextUnitFloat()) - 0.5
                    let b = Double(rng.nextUnitFloat()) - 0.5
                    value += a + b
                }
                let rounded = Int64(value.rounded())
                return Int32(min(max(rounded, range.lowerBound), range.upperBound))
            }
        }
        return AEIntegerPCM(format: format, channels: planes)
    }
}

/// Small deterministic xorshift generator used for dither and test fixtures.
public struct AEXorShift64: Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    public mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    public mutating func nextUnitFloat() -> Float {
        Float(Double(next() >> 11) / Double(UInt64(1) << 53))
    }
}
