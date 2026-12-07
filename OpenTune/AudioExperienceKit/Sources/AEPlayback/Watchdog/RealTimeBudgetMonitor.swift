import Foundation
import AEFoundation

/// Rolling render-time statistics for the audio callback.
///
/// The monitor is a plain value type with a fixed-size ring, so the render thread can record a
/// sample without allocating or blocking. It is not itself thread-safe; the playback host owns it.
public struct RealTimeBudgetMonitor: Sendable {
    public var sampleRate: Double
    public var framesPerQuantum: Int
    public private(set) var underrunCount: Int
    public private(set) var renderCount: UInt64
    private var samples: [Double]
    private var writeIndex: Int = 0
    private var filled: Int = 0

    public init(sampleRate: Double = 48_000, framesPerQuantum: Int = 256, historyCapacity: Int = 512) {
        self.sampleRate = sampleRate
        self.framesPerQuantum = framesPerQuantum
        self.underrunCount = 0
        self.renderCount = 0
        self.samples = [Double](repeating: 0, count: max(16, historyCapacity))
    }

    public var quantumBudgetMicroseconds: Double {
        guard sampleRate > 0 else { return 0 }
        return Double(framesPerQuantum) / sampleRate * 1_000_000
    }

    public mutating func record(renderMicroseconds: Double, underrun: Bool = false) {
        guard renderMicroseconds.isFinite, renderMicroseconds >= 0 else { return }
        samples[writeIndex] = renderMicroseconds
        writeIndex = (writeIndex + 1) % samples.count
        filled = min(filled + 1, samples.count)
        renderCount &+= 1
        if underrun { underrunCount &+= 1 }
    }

    public var p95Microseconds: Double {
        guard filled > 0 else { return 0 }
        let sorted = samples.prefix(filled).sorted()
        let index = min(filled - 1, Int((Double(filled) * 0.95).rounded(.up)) - 1)
        return sorted[max(0, index)]
    }

    public var p95Fraction: Double {
        let budget = quantumBudgetMicroseconds
        return budget > 0 ? p95Microseconds / budget : 0
    }

    public func telemetry(activeNodeCount: Int = 0, qualityShedLevel: Int = 0) -> AERealtimeTelemetry {
        AERealtimeTelemetry(
            renderTimeMicroseconds: filled > 0 ? samples[(writeIndex + samples.count - 1) % samples.count] : 0,
            peakRenderTimeMicroseconds: samples.prefix(filled).max() ?? 0,
            budgetMicroseconds: quantumBudgetMicroseconds,
            underrunCount: underrunCount,
            sampleRate: sampleRate,
            framesPerQuantum: framesPerQuantum,
            activeNodeCount: activeNodeCount,
            ringBufferFill: 0,
            qualityShedLevel: qualityShedLevel
        )
    }
}

/// Watches render timing across quanta and reports a pressure level.
public actor RealTimeBudgetMonitorActor {
    private var monitor: RealTimeBudgetMonitor
    private var qualityLevel: Int = 0

    public init(sampleRate: Double = 48_000, framesPerQuantum: Int = 256) {
        monitor = RealTimeBudgetMonitor(sampleRate: sampleRate, framesPerQuantum: framesPerQuantum)
    }

    public func record(renderMicroseconds: Double, underrun: Bool = false) -> AERealtimeTelemetry {
        monitor.record(renderMicroseconds: renderMicroseconds, underrun: underrun)
        let pressure = AEResourcePressure.from(renderFraction95th: monitor.p95Fraction, underruns: monitor.underrunCount)
        if pressure >= .high { qualityLevel = min(4, qualityLevel + 1) }
        return monitor.telemetry(qualityShedLevel: qualityLevel)
    }

    public func snapshot() -> AERealtimeTelemetry {
        monitor.telemetry(qualityShedLevel: qualityLevel)
    }

    public var shedLevel: Int { qualityLevel }
}

/// The stress classes used by the deterministic quality ladder.
public enum AEResourcePressure: Int, Sendable, Comparable {
    case nominal = 0
    case elevated = 1
    case high = 2
    case critical = 3

    public static func < (lhs: AEResourcePressure, rhs: AEResourcePressure) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public static func from(renderFraction95th: Double, underruns: Int) -> AEResourcePressure {
        if underruns > 0 || renderFraction95th > 0.95 { return .critical }
        if renderFraction95th > 0.7 { return .high }
        if renderFraction95th > 0.5 { return .elevated }
        return .nominal
    }
}
