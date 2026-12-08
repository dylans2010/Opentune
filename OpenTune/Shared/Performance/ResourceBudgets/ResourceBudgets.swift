import Foundation

struct MemoryBudget: Equatable, Sendable {
    var softLimitBytes: UInt64
    var hardLimitBytes: UInt64

    static func resolve(capabilities: DeviceCapabilities) -> MemoryBudget {
        let megabyte: UInt64 = 1_048_576
        let proportional = capabilities.physicalMemoryBytes / 24
        let soft = min(250 * megabyte, max(150 * megabyte, proportional))
        return MemoryBudget(softLimitBytes: soft, hardLimitBytes: soft + soft * 2 / 5)
    }
}

struct CacheBudgets: Equatable, Sendable {
    var artworkMemoryBytes: Int64
    var artworkDiskBytes: Int64
    var lyricsDiskBytes: Int64
    var translationDiskBytes: Int64
    var recommendationDiskBytes: Int64
    var temporaryStreamingBytes: Int64
    var diagnosticsBytes: Int64
}

struct PerformanceTarget: Equatable, Sendable {
    enum Unit: String, Sendable {
        case milliseconds
        case megabytes
        case percent
    }

    var metric: PerformanceMetric
    var target: Double
    var upperBudget: Double
    var unit: Unit
}

enum PerformanceTargets {
    static let all: [PerformanceTarget] = [
        PerformanceTarget(metric: .coldLaunch, target: 400, upperBudget: 800, unit: .milliseconds),
        PerformanceTarget(metric: .warmLaunch, target: 150, upperBudget: 300, unit: .milliseconds),
        PerformanceTarget(metric: .foregroundIdleMemory, target: 100, upperBudget: 150, unit: .megabytes),
        PerformanceTarget(metric: .playbackMemory, target: 130, upperBudget: 180, unit: .megabytes),
        PerformanceTarget(metric: .intensiveMemory, target: 200, upperBudget: 250, unit: .megabytes),
        PerformanceTarget(metric: .idleCPU, target: 1, upperBudget: 2, unit: .percent),
        PerformanceTarget(metric: .backgroundPlaybackCPU, target: 3, upperBudget: 5, unit: .percent),
        PerformanceTarget(metric: .foregroundCPU, target: 5, upperBudget: 10, unit: .percent),
        PerformanceTarget(metric: .playbackStartup, target: 100, upperBudget: 250, unit: .milliseconds),
        PerformanceTarget(metric: .lyricLoad, target: 50, upperBudget: 100, unit: .milliseconds),
        PerformanceTarget(metric: .tabSwitch, target: 100, upperBudget: 200, unit: .milliseconds),
        PerformanceTarget(metric: .artworkLoad, target: 50, upperBudget: 100, unit: .milliseconds),
        PerformanceTarget(metric: .mainThreadOperation, target: 5, upperBudget: 10, unit: .milliseconds),
    ]

    static func target(for metric: PerformanceMetric) -> PerformanceTarget? {
        all.first { $0.metric == metric }
    }
}
