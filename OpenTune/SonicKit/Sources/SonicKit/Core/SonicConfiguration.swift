import Foundation

/// What a set of generated sounds is rendered for. Two configurations with the
/// same `fingerprint` produce bit-identical audio, which is what the cache keys on.
public struct SonicConfiguration: Sendable, Hashable {
    /// Bumped whenever any synthesis code or constant changes the rendered audio,
    /// so audio cached by an older build is discarded.
    public static let synthesisVersion = 1

    public static let supportedSampleRates: [Double] = [44_100, 48_000]

    public var sampleRate: Double
    /// Where rendered audio is kept between launches; `nil` keeps it in memory only.
    public var persistentCacheDirectory: URL?

    public init(sampleRate: Double = 48_000, persistentCacheDirectory: URL? = SonicConfiguration.defaultCacheDirectory) {
        self.sampleRate = Self.supportedSampleRate(for: sampleRate)
        self.persistentCacheDirectory = persistentCacheDirectory
    }

    /// The rate sounds are synthesized at for hardware running at `hardwareRate`.
    /// Anything unusual (a telephony route, an unreported rate) renders at 48 kHz
    /// and is converted by the engine's mixer.
    public static func supportedSampleRate(for hardwareRate: Double) -> Double {
        supportedSampleRates.contains(hardwareRate) ? hardwareRate : 48_000
    }

    public var fingerprint: String {
        "v\(Self.synthesisVersion)-\(Int(sampleRate))"
    }

    /// `Application Support/OpenTune/SonicKit`.
    public static var defaultCacheDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("SonicKit", isDirectory: true)
    }
}

/// How strongly sounds are played.
public enum SonicIntensity: Sendable, Equatable {
    case full
    /// For Reduce Motion and screen readers: quieter, and without sweeps.
    case gentle

    public var gain: Float {
        switch self {
        case .full: 1
        case .gentle: 0.5
        }
    }
}
