import Foundation
#if canImport(CoreML)
@preconcurrency import CoreML
#endif

/// Timestamp-based latency and clock alignment between decoded frames and the model timeline.
public final class AESingLatencyManager: @unchecked Sendable {
    public let sampleRate: Double
    public let modelLatencyFrames: Int
    private let lock = NSLock()
    private var compensations: [UInt64: Double] = [:]

    public init(sampleRate: Double = 44_100, modelLatencyFrames: Int = 0) {
        self.sampleRate = sampleRate
        self.modelLatencyFrames = modelLatencyFrames
    }

    public func noteActivation(session: UInt64, startedAt: TimeInterval) {
        lock.withLock { compensations[session] = startedAt }
    }

    public func clear(session: UInt64) {
        lock.withLock { compensations.removeValue(forKey: session) }
    }

    /// Maps a rendered frame count to the playback timestamp. Render and decoder share the 44.1 kHz timeline.
    public func timestamp(forRenderedFrames frames: UInt64, sessionStart: Double) -> Double {
        sessionStart + Double(frames) / sampleRate
    }

    /// Residual drift between the playback clock and the rendered audio timeline, in milliseconds.
    public func driftMilliseconds(renderedFrames: UInt64, expectedElapsed: Double) -> Double {
        let audioElapsed = Double(renderedFrames) / sampleRate
        return (audioElapsed - expectedElapsed) * 1000
    }
}

/// Selects an effective processing profile from user quality, thermal pressure and measured speed.
public final class AESingQualityManager: @unchecked Sendable {
    private let lock = NSLock()
    private var requested: AESingQualityProfile
    private var effective: AESingQualityProfile
    private var slowWindows = 0
    private var fastWindows = 0

    public init(profile: AESingQualityProfile = .automatic) {
        self.requested = profile
        self.effective = profile
    }

    public var profile: AESingQualityProfile { lock.withLock { effective } }
    public var requestedProfile: AESingQualityProfile { lock.withLock { requested } }

    public func setProfile(_ profile: AESingQualityProfile) {
        lock.withLock {
            requested = profile
            effective = profile
            slowWindows = 0
            fastWindows = 0
        }
    }

    /// Adapts only Automatic mode. Real-time factor is inference time divided by hop playback time.
    public func observe(realTimeFactor: Double, thermalPressure: AESingThermalPressure) {
        lock.withLock {
            guard requested == .automatic else {
                effective = requested
                return
            }
            let order: [AESingQualityProfile] = [.efficient, .balanced, .highQuality]
            var index = order.firstIndex(of: effective) ?? (order.count - 1)
            if thermalPressure == .serious || thermalPressure == .critical {
                index = 0
                effective = order[index]
                return
            }
            if thermalPressure == .fair, index > 1 { index -= 1 }
            if realTimeFactor > 0.85 {
                slowWindows += 1
                fastWindows = 0
                if slowWindows >= 2, index > 0 {
                    index -= 1
                    slowWindows = 0
                }
            } else if realTimeFactor < 0.45 {
                fastWindows += 1
                slowWindows = 0
                if fastWindows >= 8, index < order.count - 1 {
                    index += 1
                    fastWindows = 0
                }
            } else {
                slowWindows = 0
                fastWindows = 0
            }
            effective = order[index]
        }
    }

    #if canImport(CoreML)
    public func computeUnits(for profile: AESingQualityProfile) -> MLComputeUnits {
        switch profile {
        case .highQuality, .automatic: return .all
        case .balanced: return .cpuAndGPU
        case .efficient: return .cpuOnly
        }
    }
    #endif
}

public enum AESingThermalPressure: String, Sendable {
    case nominal, fair, serious, critical
}

/// Reads system thermal/battery pressure. The host app can also push its shared performance policy.
public final class AESingThermalManager: @unchecked Sendable {
    private let lock = NSLock()
    private var override: AESingThermalPressure?

    public init() {}

    public func update(pressure: AESingThermalPressure) {
        lock.withLock { override = pressure }
    }

    public var pressure: AESingThermalPressure {
        if let override = lock.withLock({ override }) { return override }
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .fair
        }
    }

    public var isLowPowerMode: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
}

/// Bounded-memory and policy coordinator. It never allocates per song and never grows with song duration.
public final class AESingResourceManager: @unchecked Sendable {
    public static let maximumProcessedRingFrames = 262_144
    private let lock = NSLock()
    private var thermal = AESingThermalManager()
    private var lowPowerOverride: Bool?

    public init(thermal: AESingThermalManager = AESingThermalManager()) {
        self.thermal = thermal
    }

    public var thermalManager: AESingThermalManager { thermal }
    public var thermalPressure: AESingThermalPressure { thermal.pressure }
    public var isLowPowerMode: Bool { lock.withLock { lowPowerOverride ?? thermal.isLowPowerMode } }

    public func updateThermalPressure(_ pressure: AESingThermalPressure) {
        thermal.update(pressure: pressure)
    }

    public func updateLowPowerMode(_ enabled: Bool) {
        lock.withLock { lowPowerOverride = enabled }
    }

    /// Returns true when processing should continue. Playback always stays on original audio if false.
    public func allowsProcessing(realTimeFactor: Double?) -> Bool {
        if thermal.pressure == .critical { return false }
        if isLowPowerMode, thermal.pressure == .serious { return false }
        if let rtf = realTimeFactor, rtf > 2.5 { return false }
        return true
    }
}
