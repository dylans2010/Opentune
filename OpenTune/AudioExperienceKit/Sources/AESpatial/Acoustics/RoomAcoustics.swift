import Foundation
import AEFoundation
import CAEDSP

/// A room preset with physically meaningful dimensions and octave-band decay.
public enum AERoomPreset: String, Codable, Sendable, Hashable, CaseIterable {
    case original
    case studio
    case intimate
    case concert
    case theater
    case arena
    case custom

    public var displayName: String {
        switch self {
        case .original: "Original"
        case .studio: "Studio Reference"
        case .intimate: "Intimate Lounge"
        case .concert: "Concert Hall"
        case .theater: "Acoustic Theater"
        case .arena: "Live Arena"
        case .custom: "Custom Room"
        }
    }

    public var dimensionsMeters: (width: Double, depth: Double, height: Double) {
        switch self {
        case .original: (0, 0, 0)
        case .studio: (7, 9, 3.4)
        case .intimate: (10, 12, 4)
        case .concert: (26, 38, 16)
        case .theater: (18, 26, 12)
        case .arena: (55, 85, 28)
        case .custom: (14, 20, 6)
        }
    }

    /// RT60 in seconds for low / mid / high octave groups.
    public var rt60: (low: Double, mid: Double, high: Double) {
        switch self {
        case .original: (0, 0, 0)
        case .studio: (0.24, 0.20, 0.16)
        case .intimate: (0.7, 0.6, 0.45)
        case .concert: (3.4, 2.6, 1.5)
        case .theater: (2.0, 1.6, 1.0)
        case .arena: (5.0, 4.0, 2.2)
        case .custom: (1.4, 1.2, 0.8)
        }
    }

    public var preDelayMilliseconds: Double {
        switch self {
        case .original: 0
        case .studio: 6
        case .intimate: 12
        case .concert: 34
        case .theater: 24
        case .arena: 58
        case .custom: 20
        }
    }

    public var isBypassed: Bool { self == .original }
}

/// Deterministic room acoustics: early reflections from an image-source model and late decay from a
/// unitary feedback delay network.
public struct AERoomAcousticsEngine: Sendable {
    public init() {}

    /// Renders the early reflection taps for a source/listener pair.
    public func earlyReflections(
        room: AERoomPreset,
        source: AEPosition3D,
        listener: AEPosition3D,
        absorption: Double = 0.35,
        maximumOrder: Int = 2
    ) throws(AEError) -> [AEEarlyReflection] {
        guard !room.isBypassed else { return [] }
        let dimensions = room.dimensionsMeters
        let model = ae_image_source_create(dimensions.width, dimensions.depth, dimensions.height, Int32(maximumOrder))
        guard let model else {
            throw AEError(code: .capabilityUnavailable, message: "Unable to create the image-source model.")
        }
        defer { ae_image_source_destroy(model) }
        var reflections = [ae_early_reflection](repeating: ae_early_reflection(), count: 128)
        let count = reflections.withUnsafeMutableBufferPointer { buffer -> Int32 in
            ae_image_source_generate(
                model,
                source.x, source.y, source.z,
                listener.x, listener.y, listener.z,
                absorption,
                buffer.baseAddress,
                Int32(buffer.count)
            )
        }
        guard count >= 0 else {
            throw AEError(code: .invalidArgument, message: "Invalid room geometry for the image-source model.")
        }
        return reflections.prefix(Int(count)).map {
            AEEarlyReflection(
                delaySeconds: $0.delay_seconds,
                azimuthDegrees: $0.azimuth_deg,
                elevationDegrees: $0.elevation_deg,
                gain: $0.gain,
                reflectionOrder: Int($0.reflection_order)
            )
        }
    }

    /// Renders the late reverb tail of a unit impulse. The output is wet only.
    public func renderLateTail(
        room: AERoomPreset,
        sampleRate: Double,
        seconds: Double,
        modulationDepth: Double = 0.15
    ) throws(AEError) -> AEFloatPCM {
        guard !room.isBypassed else {
            throw AEError(code: .invalidArgument, message: "Original bypass has no reverb tail.")
        }
        guard sampleRate >= 8_000, sampleRate <= 192_000, seconds > 0, seconds <= 30 else {
            throw AEError(code: .invalidArgument, message: "Invalid reverb render length or sample rate.")
        }
        let dimensions = room.dimensionsMeters
        let scale = min(max(dimensions.width / 14, 0.2), 4)
        let rt60 = room.rt60
        let reverb = ae_fdn_reverb_create(
            sampleRate,
            max(rt60.low, 0.05),
            max(rt60.mid, 0.05),
            max(rt60.high, 0.05),
            scale,
            modulationDepth
        )
        guard let reverb else {
            throw AEError(code: .capabilityUnavailable, message: "Unable to create the FDN reverb.")
        }
        defer { ae_fdn_reverb_destroy(reverb) }

        let frames = Int(seconds * sampleRate)
        let block = 256
        var left = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        var inputLeft = [Double](repeating: 0, count: block)
        var inputRight = [Double](repeating: 0, count: block)
        var outputLeft = [Double](repeating: 0, count: block)
        var outputRight = [Double](repeating: 0, count: block)
        inputLeft[0] = 1
        var position = 0
        while position < frames {
            let count = min(block, frames - position)
            inputLeft.withUnsafeBufferPointer { leftIn in
                inputRight.withUnsafeBufferPointer { rightIn in
                    outputLeft.withUnsafeMutableBufferPointer { leftOut in
                        outputRight.withUnsafeMutableBufferPointer { rightOut in
                            ae_fdn_reverb_process(
                                reverb,
                                leftIn.baseAddress,
                                rightIn.baseAddress,
                                leftOut.baseAddress,
                                rightOut.baseAddress,
                                Int32(count)
                            )
                        }
                    }
                }
            }
            for index in 0..<count {
                left[position + index] = Float(outputLeft[index])
                right[position + index] = Float(outputRight[index])
            }
            for index in 0..<block {
                inputLeft[index] = 0
                inputRight[index] = 0
            }
            position += count
        }
        let format = AEAudioFormat(sampleRate: sampleRate, sampleFormat: .float32, channelLayout: .stereo, codec: "LPCM")
        return AEFloatPCM(format: format, channels: [left, right])
    }
}

/// RT60 measured from a rendered impulse response, not read from the preset table.
public struct AERT60Measurement: Codable, Sendable, Hashable {
    public var lowSeconds: Double
    public var midSeconds: Double
    public var highSeconds: Double
    public var method: String

    public init(lowSeconds: Double, midSeconds: Double, highSeconds: Double, method: String) {
        self.lowSeconds = lowSeconds
        self.midSeconds = midSeconds
        self.highSeconds = highSeconds
        self.method = method
    }
}

extension AERoomAcousticsEngine {
    /// Measures the decay of the rendered tail with Schroeder backward integration and a T30 fit.
    public func measureRT60(
        room: AERoomPreset,
        sampleRate: Double = 48_000
    ) throws(AEError) -> AERT60Measurement {
        guard !room.isBypassed else {
            throw AEError(code: .invalidArgument, message: "Original bypass has no measurable decay.")
        }
        let design = room.rt60
        let seconds = min(10, max(1.5, design.mid * 2.2))
        let tail = try renderLateTail(room: room, sampleRate: sampleRate, seconds: seconds, modulationDepth: 0)
        guard let channel = tail.channels.first, channel.count > 64 else {
            throw AEError(code: .internalFailure, message: "The reverb tail is too short to measure.")
        }
        let low = Self.decaySeconds(samples: Self.bandpass(channel, sampleRate: sampleRate, frequency: 250), sampleRate: sampleRate)
        let mid = Self.decaySeconds(samples: Self.bandpass(channel, sampleRate: sampleRate, frequency: 1_000), sampleRate: sampleRate)
        let high = Self.decaySeconds(samples: Self.bandpass(channel, sampleRate: sampleRate, frequency: 4_000), sampleRate: sampleRate)
        let measuredAll = low != nil && mid != nil && high != nil
        return AERT60Measurement(
            lowSeconds: low ?? design.low,
            midSeconds: mid ?? design.mid,
            highSeconds: high ?? design.high,
            method: measuredAll ? "Schroeder T30 (rendered IR)" : "preset design (IR too short)"
        )
    }

    /// RT60 estimated from a -5 dB to -25 dB linear fit of the backward-integrated energy.
    public static func decaySeconds(samples: [Float], sampleRate: Double) -> Double? {
        guard samples.count > 64, sampleRate > 0 else { return nil }
        var energy = [Double](repeating: 0, count: samples.count)
        var running = 0.0
        for index in stride(from: samples.count - 1, through: 0, by: -1) {
            let value = Double(samples[index])
            running += value * value
            energy[index] = running
        }
        guard let peak = energy.first, peak > 0 else { return nil }
        var points: [(x: Double, y: Double)] = []
        for (index, value) in energy.enumerated() {
            guard value > 0 else { continue }
            let decibels = 10 * log10(value / peak)
            if decibels <= -5, decibels >= -25 {
                points.append((Double(index) / sampleRate, decibels))
            }
        }
        guard points.count >= 32 else { return nil }
        let count = Double(points.count)
        let meanX = points.reduce(0) { $0 + $1.x } / count
        let meanY = points.reduce(0) { $0 + $1.y } / count
        var numerator = 0.0
        var denominator = 0.0
        for point in points {
            numerator += (point.x - meanX) * (point.y - meanY)
            denominator += (point.x - meanX) * (point.x - meanX)
        }
        guard denominator > 0 else { return nil }
        let slope = numerator / denominator
        guard slope < -0.05 else { return nil }
        return min(30, -60 / slope)
    }

    /// RBJ band-pass biquad applied in place to isolate an octave group.
    static func bandpass(_ samples: [Float], sampleRate: Double, frequency: Double, q: Double = 1) -> [Float] {
        let w0 = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(w0) / (2 * q)
        let a0 = 1 + alpha
        let b0 = alpha / a0
        let b2 = -alpha / a0
        let a1 = (-2 * cos(w0)) / a0
        let a2 = (1 - alpha) / a0
        var x1 = 0.0
        var x2 = 0.0
        var y1 = 0.0
        var y2 = 0.0
        var output = [Float](repeating: 0, count: samples.count)
        for index in 0..<samples.count {
            let x0 = Double(samples[index])
            let y0 = b0 * x0 + b2 * x2 - a1 * y1 - a2 * y2
            output[index] = Float(y0)
            x2 = x1; x1 = x0; y2 = y1; y1 = y0
        }
        return output
    }
}

/// One early reflection from the image-source model.
public struct AEEarlyReflection: Codable, Sendable, Hashable {
    public var delaySeconds: Double
    public var azimuthDegrees: Double
    public var elevationDegrees: Double
    public var gain: Double
    public var reflectionOrder: Int

    public init(delaySeconds: Double, azimuthDegrees: Double, elevationDegrees: Double, gain: Double, reflectionOrder: Int) {
        self.delaySeconds = delaySeconds
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.gain = gain
        self.reflectionOrder = reflectionOrder
    }
}
