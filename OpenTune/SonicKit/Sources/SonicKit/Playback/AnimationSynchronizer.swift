import Foundation

/// A moment on the audio clock: the host time at which an animation reported
/// an event. Everything that event schedules is placed relative to it.
public struct SonicAnchor: Sendable, Equatable {
    public let hostTime: UInt64

    public init(hostTime: UInt64) {
        self.hostTime = hostTime
    }
}

/// Turns the animation's times into times on the audio clock.
///
/// The animation reports each event together with how far ahead its visible
/// moments lie. The synchronizer stamps the event with the host clock — the
/// clock audio is rendered against — and converts each of those distances to a
/// host time, so sounds are scheduled once, to the sample, instead of being
/// fired by timers that could drift away from the picture.
public struct AnimationSynchronizer: Sendable {
    public let secondsPerTick: Double
    /// Output latency beyond this is not compensated for.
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

    /// When to start rendering a sound that should be heard `offset` seconds
    /// after `anchor`. The output's latency is taken off, so the sound is
    /// heard on time even over Bluetooth — but never by reaching back before
    /// `now`, which would cut off the sound's start.
    public func hostTime(for offset: Double, after anchor: SonicAnchor, outputLatency: Double, now: UInt64) -> UInt64 {
        let target = anchor.hostTime &+ ticks(offset)
        let compensation = ticks(min(max(outputLatency, 0), Self.maximumCompensation))
        let compensated = target > compensation ? target - compensation : 0
        return max(compensated, min(now, target))
    }
}
