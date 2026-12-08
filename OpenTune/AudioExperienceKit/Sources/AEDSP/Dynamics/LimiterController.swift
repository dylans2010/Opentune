import AEFoundation
import Foundation

public struct LimiterController: Sendable, Hashable {
    public var configuration: AELimiterConfiguration

    public init(configuration: AELimiterConfiguration = AELimiterConfiguration()) {
        self.configuration = configuration
    }

    public var sanitized: AELimiterConfiguration {
        var copy = configuration
        copy.ceilingDBTP = min(max(copy.ceilingDBTP, -12), 0)
        copy.lookaheadMilliseconds = min(max(copy.lookaheadMilliseconds, 1.5), 5)
        copy.releaseMilliseconds = min(max(copy.releaseMilliseconds, 20), 1_000)
        if ![1, 2, 4, 8].contains(copy.oversamplingFactor) { copy.oversamplingFactor = 4 }
        return copy
    }

    public var ceilingLinear: Double {
        pow(10, sanitized.ceilingDBTP / 20)
    }

    public func latencyFrames(sampleRate: Double) -> Int {
        guard configuration.isEnabled, sampleRate > 0 else { return 0 }
        return Int((sanitized.lookaheadMilliseconds / 1_000 * sampleRate).rounded())
    }

    public func oversampledLookaheadFrames(sampleRate: Double) -> Int {
        latencyFrames(sampleRate: sampleRate) * sanitized.oversamplingFactor
    }

    public func isActive(forTruePeakDBTP truePeak: Double) -> Bool {
        configuration.isEnabled && truePeak > sanitized.ceilingDBTP
    }

    public var displaySummary: String {
        String(
            format: "%.1f dBTP ceiling · %.1f ms lookahead · %.0f ms release · %dx",
            sanitized.ceilingDBTP,
            sanitized.lookaheadMilliseconds,
            sanitized.releaseMilliseconds,
            sanitized.oversamplingFactor
        )
    }
}

public struct TransientShaperConfig: Sendable, Hashable, Codable {
    public var isEnabled: Bool
    public var attackDB: Double
    public var sustainDB: Double
    public var sensitivity: Double

    public init(isEnabled: Bool = false, attackDB: Double = 0, sustainDB: Double = 0, sensitivity: Double = 0.5) {
        self.isEnabled = isEnabled
        self.attackDB = attackDB
        self.sustainDB = sustainDB
        self.sensitivity = sensitivity
    }

    public var isEffective: Bool {
        isEnabled && (abs(attackDB) > 0.01 || abs(sustainDB) > 0.01)
    }

    public func sanitized() -> TransientShaperConfig {
        var copy = self
        copy.attackDB = min(max(attackDB, -12), 12)
        copy.sustainDB = min(max(sustainDB, -12), 12)
        copy.sensitivity = min(max(sensitivity, 0), 1)
        return copy
    }
}
