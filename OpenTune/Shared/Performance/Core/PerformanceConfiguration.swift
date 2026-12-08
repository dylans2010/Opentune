import Foundation

struct PerformanceConfiguration: Equatable, Sendable {
    var thermalRecoveryCooldown: [ThermalLevel: TimeInterval] = [.critical: 90, .serious: 60, .fair: 30]
    var thermalFlapWindow: TimeInterval = 600
    var thermalFlapPenalty: Double = 2
    var thermalHistoryLimit = 32

    var memoryRecoveryCooldown: TimeInterval = 30
    var footprintReclaimInterval: TimeInterval = 60

    var userIdleInterval: TimeInterval = 30
    var interactionHold: TimeInterval = 0.45
    var playbackStartHold: TimeInterval = 4

    var cpuBaseSampleInterval: TimeInterval = 20
    var cpuMaxSampleInterval: TimeInterval = 120
    var cpuWatchSampleInterval: TimeInterval = 5
    var cpuContentionPercent: Double = 80
    var cpuContentionClearPercent: Double = 40
    var cpuIdlePercent: Double = 2

    var schedulerQueueLimits: [WorkloadPriority: Int] = [.high: 512, .normal: 128, .low: 64, .discretionary: 32]
    var schedulerAgingInterval: TimeInterval = 20

    var lowStorageBytes: Int64 = 1_000_000_000
    var criticalStorageBytes: Int64 = 200_000_000
    var abandonedTemporaryFileAge: TimeInterval = 3 * 86_400

    var crashLoopThreshold = 3
    var stableLaunchInterval: TimeInterval = 15

    var diagnosticsEventLimit = 400
    var diagnosticsDiskBudgetBytes: Int64 = 10 * 1024 * 1024

    static let standard = PerformanceConfiguration()
}
