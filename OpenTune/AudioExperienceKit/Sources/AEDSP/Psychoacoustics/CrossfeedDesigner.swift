import AEFoundation
import Foundation

public struct AECrossfeedSettings: Sendable, Hashable {
    public var amount: Double
    public var delayMicroseconds: Double
    public var cutoffHz: Double
    public var latencyFrames: Int

    public init(amount: Double, delayMicroseconds: Double, cutoffHz: Double, latencyFrames: Int) {
        self.amount = amount
        self.delayMicroseconds = delayMicroseconds
        self.cutoffHz = cutoffHz
        self.latencyFrames = latencyFrames
    }

    public var displaySummary: String {
        String(format: "%.0f %% · %.0f µs · %.0f Hz low-pass", amount * 100, delayMicroseconds, cutoffHz)
    }
}

public enum CrossfeedDesigner {
    public static func design(amount: Double, sampleRate: Double) -> AECrossfeedSettings {
        let clamped = min(max(amount, 0), 1)
        let delayMicroseconds = 250 + 50 * clamped
        let cutoff = 700 - 100 * clamped
        let latency = Int((delayMicroseconds / 1_000_000 * sampleRate).rounded())
        return AECrossfeedSettings(
            amount: clamped,
            delayMicroseconds: delayMicroseconds,
            cutoffHz: cutoff,
            latencyFrames: latency
        )
    }

    public static func isEffective(amount: Double) -> Bool {
        amount > 0.001
    }
}
