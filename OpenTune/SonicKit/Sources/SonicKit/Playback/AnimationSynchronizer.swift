import Foundation

public struct SonicAnchor: Sendable, Equatable {
    public let hostTime: UInt64

    public init(hostTime: UInt64) {
        self.hostTime = hostTime
    }
}

public struct AnimationSynchronizer: Sendable {
    public let secondsPerTick: Double
    public static let maximumCompensation = 0.3

    public init() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        secondsPerTick = Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }

    public init(secondsPerTick: Double) {
        self.secondsPerTick = secondsPerTick
    }

    public func now() -> SonicAnchor {
        SonicAnchor(hostTime: mach_absolute_time())
    }

    public func ticks(_ seconds: Double) -> UInt64 {
        UInt64((max(seconds, 0) / secondsPerTick).rounded())
    }

    public func seconds(from start: UInt64, to end: UInt64) -> Double {
        end >= start ? Double(end - start) * secondsPerTick : -Double(start - end) * secondsPerTick
    }

    public func hostTime(for offset: Double, after anchor: SonicAnchor, outputLatency: Double, now: UInt64) -> UInt64 {
        let target = anchor.hostTime &+ ticks(offset)
        let compensation = ticks(min(max(outputLatency, 0), Self.maximumCompensation))
        let compensated = target > compensation ? target - compensation : 0
        return max(compensated, min(now, target))
    }
}
