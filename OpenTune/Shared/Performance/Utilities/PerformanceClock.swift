import Foundation

protocol PerformanceClock: Sendable {
    var now: TimeInterval { get }
}

struct SystemPerformanceClock: PerformanceClock {
    var now: TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }
}
