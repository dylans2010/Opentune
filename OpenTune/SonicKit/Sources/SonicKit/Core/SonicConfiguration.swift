import Foundation

public struct SonicConfiguration: Sendable, Hashable {
    public static let synthesisVersion = 2

    public static let supportedSampleRates: [Double] = [44_100, 48_000]

    public var sampleRate: Double
    public var persistentCacheDirectory: URL?

    public init(sampleRate: Double = 48_000, persistentCacheDirectory: URL? = SonicConfiguration.defaultCacheDirectory) {
        self.sampleRate = Self.supportedSampleRate(for: sampleRate)
        self.persistentCacheDirectory = persistentCacheDirectory
    }

    public static func supportedSampleRate(for hardwareRate: Double) -> Double {
        supportedSampleRates.contains(hardwareRate) ? hardwareRate : 48_000
    }

    public var fingerprint: String {
        "v\(Self.synthesisVersion)-\(Int(sampleRate))"
    }

    public static var defaultCacheDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("SonicKit", isDirectory: true)
    }
}

public enum SonicIntensity: Sendable, Equatable {
    case full
    case gentle

    public var gain: Float {
        switch self {
        case .full: 1
        case .gentle: 0.5
        }
    }
}
