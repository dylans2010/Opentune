import Foundation

/// The SDK-wide superclock: an exact integer timebase that represents every supported audio rate
/// and common video/lyric frame rates without rounding.
///
/// `282_240_000 = 2^? · …` is divisible by 44.1 k, 48 k, 88.2 k, 96 k, 176.4 k, 192 k, 352.8 k and
/// 384 kHz, and by 24, 25, 30 and 60 fps.
public enum AESuperclock {
    public static let rate: Int64 = 282_240_000

    public static func ticks(seconds: Double) -> Int64 {
        guard seconds.isFinite else { return 0 }
        return Int64((seconds * Double(rate)).rounded())
    }

    public static func seconds(ticks: Int64) -> Double {
        Double(ticks) / Double(rate)
    }

    public static func ticks(frames: Int64, sampleRate: Double) -> Int64 {
        guard sampleRate > 0 else { return 0 }
        return Int64((Double(frames) / sampleRate * Double(rate)).rounded())
    }

    public static func frames(ticks: Int64, sampleRate: Double) -> Int64 {
        guard sampleRate > 0 else { return 0 }
        return Int64((Double(ticks) / Double(rate) * sampleRate).rounded())
    }

    /// Exact ticks per sample at a supported rate, when the rate divides the superclock.
    public static func exactTicksPerSample(sampleRate: Double) -> Int64? {
        guard sampleRate > 0 else { return nil }
        let denominator = Int64((sampleRate * 1000).rounded())
        guard denominator > 0, rate % denominator == 0 else { return nil }
        return rate / denominator
    }
}

/// A position inside a source, expressed in frames at the source sample rate.
public struct AESampleTime: Codable, Sendable, Hashable, Comparable {
    public var frames: Int64
    public var sampleRate: Double

    public init(frames: Int64, sampleRate: Double) {
        self.frames = frames
        self.sampleRate = sampleRate
    }

    public init(seconds: Double, sampleRate: Double) {
        self.sampleRate = sampleRate
        self.frames = Int64((max(0, seconds) * sampleRate).rounded())
    }

    public var seconds: Double {
        sampleRate > 0 ? Double(frames) / sampleRate : 0
    }

    public var superclockTicks: Int64 {
        AESuperclock.ticks(frames: frames, sampleRate: sampleRate)
    }

    public func converted(toSampleRate newRate: Double) -> AESampleTime {
        AESampleTime(seconds: seconds, sampleRate: newRate)
    }

    public static func < (lhs: AESampleTime, rhs: AESampleTime) -> Bool { lhs.seconds < rhs.seconds }
}

/// Time signature metadata that never guesses without a confidence value.
public struct AETimeSignature: Codable, Sendable, Hashable {
    public var beatsPerBar: Int
    public var beatUnit: Int
    public var confidence: Double

    public init(beatsPerBar: Int, beatUnit: Int, confidence: Double) {
        self.beatsPerBar = beatsPerBar
        self.beatUnit = beatUnit
        self.confidence = min(max(confidence, 0), 1)
    }

    public var displayName: String { "\(beatsPerBar)/\(beatUnit)" }
}
