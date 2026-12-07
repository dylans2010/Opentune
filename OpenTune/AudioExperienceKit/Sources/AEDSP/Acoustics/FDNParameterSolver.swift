import AEFoundation
import Foundation

/// Parameters for a unitary feedback-delay-network late reverberator.
public struct AEFDNParameters: Sendable, Hashable {
    public var delayMilliseconds: [Double]
    public var rt60LowSeconds: Double
    public var rt60MidSeconds: Double
    public var rt60HighSeconds: Double
    public var roomScale: Double
    public var modulationDepth: Double
    public var preDelayMilliseconds: Double
    public var highFrequencyDamping: Double

    public init(
        delayMilliseconds: [Double],
        rt60LowSeconds: Double,
        rt60MidSeconds: Double,
        rt60HighSeconds: Double,
        roomScale: Double,
        modulationDepth: Double,
        preDelayMilliseconds: Double,
        highFrequencyDamping: Double
    ) {
        self.delayMilliseconds = delayMilliseconds
        self.rt60LowSeconds = rt60LowSeconds
        self.rt60MidSeconds = rt60MidSeconds
        self.rt60HighSeconds = rt60HighSeconds
        self.roomScale = roomScale
        self.modulationDepth = modulationDepth
        self.preDelayMilliseconds = preDelayMilliseconds
        self.highFrequencyDamping = highFrequencyDamping
    }

    public var lineCount: Int { delayMilliseconds.count }

    public var displaySummary: String {
        String(
            format: "%d lines · RT60 %.2f/%.2f/%.2f s · pre-delay %.0f ms",
            lineCount,
            rt60LowSeconds,
            rt60MidSeconds,
            rt60HighSeconds,
            preDelayMilliseconds
        )
    }
}

/// Maps room profiles to physically plausible FDN delay lengths.
///
/// Delay lengths are chosen as distinct primes **in samples at the design sample rate**, which makes
/// them pairwise coprime and keeps the mode density even. Because a prime in samples only remains
/// prime at that rate, the parameters carry the rate they were solved for.
public enum FDNParameterSolver {

    /// Base delays in milliseconds at a 44.1 kHz design rate.
    public static let baseDelays: [Double] = [43.1, 47.9, 53.7, 59.3, 61.7, 67.1, 71.9, 73.3]
    public static let defaultDesignRate = 44_100.0

    public static func solve(profile: AERoomProfile, sampleRate: Double = defaultDesignRate) -> AEFDNParameters {
        let volumeScale = pow(profile.geometry.volumeCubicMeters / (14 * 20 * 6), 1.0 / 3.0)
        let scale = min(max(volumeScale, 0.5), 2.6)
        let rate = max(8_000, sampleRate)
        let samples = primeDelaySamples(roomScale: scale, sampleRate: rate)
        let delays = samples.map { Double($0) / rate * 1_000 }
        let highDamping = min(0.85, max(0.1, (1 - profile.rt60HighSeconds / max(profile.rt60MidSeconds, 0.01)) * 2))
        return AEFDNParameters(
            delayMilliseconds: delays,
            rt60LowSeconds: profile.rt60LowSeconds,
            rt60MidSeconds: profile.rt60MidSeconds,
            rt60HighSeconds: profile.rt60HighSeconds,
            roomScale: scale,
            modulationDepth: 0.0003 + 0.0004 * profile.diffusion,
            preDelayMilliseconds: profile.preDelayMilliseconds,
            highFrequencyDamping: highDamping
        )
    }

    /// Distinct prime delay lengths near the scaled base values.
    public static func primeDelaySamples(roomScale: Double, sampleRate: Double) -> [Int] {
        var result: [Int] = []
        var minimum = 31
        for base in baseDelays {
            let target = max(minimum, Int((base / 1_000 * sampleRate * roomScale).rounded()))
            var candidate = target | 1
            while !isPrime(candidate) { candidate += 2 }
            result.append(candidate)
            minimum = candidate + 8
        }
        return result
    }

    /// Absorption gain per feedback pass for a delay, so the line decays to -60 dB in `rt60`.
    public static func feedbackGain(rt60Seconds: Double, delaySeconds: Double) -> Double {
        guard rt60Seconds > 0, delaySeconds > 0 else { return 0 }
        return pow(10, -3 * delaySeconds / rt60Seconds)
    }

    /// Per-line feedback gains for each band.
    public static func feedbackGains(parameters: AEFDNParameters) -> (low: [Double], mid: [Double], high: [Double]) {
        let delays = parameters.delayMilliseconds.map { $0 / 1_000 }
        return (
            delays.map { feedbackGain(rt60Seconds: parameters.rt60LowSeconds, delaySeconds: $0) },
            delays.map { feedbackGain(rt60Seconds: parameters.rt60MidSeconds, delaySeconds: $0) },
            delays.map { feedbackGain(rt60Seconds: parameters.rt60HighSeconds, delaySeconds: $0) }
        )
    }

    /// Total late-reverb energy estimate for diagnostics (limiter/ducking decisions).
    public static func wetEnergy(parameters: AEFDNParameters) -> Double {
        let gains = feedbackGains(parameters: parameters)
        return gains.mid.reduce(0) { $0 + $1 * $1 } / Double(max(1, gains.mid.count))
    }

    private static func isPrime(_ value: Int) -> Bool {
        guard value > 2, value % 2 != 0 else { return value == 2 }
        var divisor = 3
        while divisor * divisor <= value {
            if value % divisor == 0 { return false }
            divisor += 2
        }
        return true
    }
}
