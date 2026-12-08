import Foundation
import os
@testable import AppPerformance

final class ManualClock: PerformanceClock, Sendable {
    private let value = OSAllocatedUnfairLock(initialState: TimeInterval(1_000))

    var now: TimeInterval { value.withLock { $0 } }

    func advance(_ seconds: TimeInterval) {
        value.withLock { $0 += seconds }
    }
}

final class LimitsBox: Sendable {
    private let value: OSAllocatedUnfairLock<ConcurrencyLimits>

    init(total: Int, high: Int = 8, normal: Int, low: Int, discretionary: Int) {
        value = OSAllocatedUnfairLock(initialState: ConcurrencyLimits(
            total: total,
            perPriority: [.high: high, .normal: normal, .low: low, .discretionary: discretionary]
        ))
    }

    var limits: ConcurrencyLimits { value.withLock { $0 } }

    func set(_ priority: WorkloadPriority, _ limit: Int) {
        value.withLock { $0.perPriority[priority] = limit }
    }
}

actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}

actor Recorder<Value: Sendable> {
    private(set) var values: [Value] = []

    func append(_ value: Value) { values.append(value) }
}

final class MemoryLaunchStore: LaunchHealthStore, Sendable {
    private let values = OSAllocatedUnfairLock(initialState: [String: Int]())

    func integer(forKey key: String) -> Int { values.withLock { $0[key] ?? 0 } }
    func set(_ value: Int, forKey key: String) { values.withLock { $0[key] = value } }
}

final class MemorySignatureStore: IntelligenceSignatureStore, Sendable {
    private let values = OSAllocatedUnfairLock(initialState: [String: String]())

    func loadSignatures() -> [String: String] { values.withLock { $0 } }
    func saveSignatures(_ signatures: [String: String]) { values.withLock { $0 = signatures } }
}

func eventually(
    timeout: TimeInterval = 5,
    _ condition: @Sendable () async -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return await condition()
}

func makeState(_ mutate: (inout PerformanceState) -> Void = { _ in }) -> PerformanceState {
    var state = PerformanceState()
    state.phase = .active
    state.capabilities = DeviceCapabilities(physicalMemoryBytes: 8 * 1_073_741_824, processorCount: 6, maximumFramesPerSecond: 120)
    state.battery = BatteryStatus(charge: .unplugged, level: 0.8)
    mutate(&state)
    return state
}

func temporaryDirectory(_ name: String = UUID().uuidString) -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("AppPerformanceTests-\(name)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
