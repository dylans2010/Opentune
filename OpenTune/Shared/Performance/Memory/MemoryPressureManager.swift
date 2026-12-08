import Foundation
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Darwin)
import Darwin
#endif

enum MemoryFootprint {
    static func currentBytes() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return info.phys_footprint
    }

    static func availableBytes() -> UInt64? {
        #if os(iOS) || os(tvOS) || os(visionOS)
        let available = os_proc_available_memory()
        return available > 0 ? UInt64(available) : nil
        #else
        return nil
        #endif
    }
}

@MainActor
final class MemoryPressureManager {
    private let coordinator: PerformanceCoordinator
    private let resources: MemoryResourceManager
    private let clock: any PerformanceClock
    private var source: (any DispatchSourceMemoryPressure)?
    private var observer: NSObjectProtocol?
    private var recoveryTask: Task<Void, Never>?
    private var lastFootprintReclaim: TimeInterval?
    private var footprintBackoff = 1.0
    private(set) var level: MemoryPressureLevel = .normal
    private(set) var warningCount = 0
    private(set) var criticalCount = 0
    var onPressure: (@MainActor (_ level: MemoryPressureLevel, _ footprintBytes: UInt64?) -> Void)?

    init(
        coordinator: PerformanceCoordinator,
        resources: MemoryResourceManager,
        clock: any PerformanceClock = SystemPerformanceClock()
    ) {
        self.coordinator = coordinator
        self.resources = resources
        self.clock = clock
    }

    func start() {
        guard source == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical, .normal], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let event = self.source?.data else { return }
                if event.contains(.critical) {
                    self.handle(.critical)
                } else if event.contains(.warning) {
                    self.handle(.warning)
                } else if event.contains(.normal) {
                    self.handle(.normal)
                }
            }
        }
        source.resume()
        self.source = source
        #if canImport(UIKit) && !os(watchOS)
        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(.critical) }
        }
        #endif
    }

    func handle(_ incoming: MemoryPressureLevel) {
        recoveryTask?.cancel()
        recoveryTask = nil
        guard incoming != .normal else {
            setLevel(.normal)
            return
        }
        if incoming == .critical { criticalCount += 1 } else { warningCount += 1 }
        setLevel(max(level, incoming))
        onPressure?(incoming, MemoryFootprint.currentBytes())
        resources.reclaim(for: incoming)
        let cooldown = coordinator.configuration.memoryRecoveryCooldown
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(cooldown))
            guard !Task.isCancelled else { return }
            self?.setLevel(.normal)
        }
    }

    @discardableResult
    func evaluateFootprint(_ footprint: UInt64? = MemoryFootprint.currentBytes()) -> Bool {
        guard level == .normal, let footprint else { return false }
        guard footprint >= resources.budget.softLimitBytes else {
            footprintBackoff = 1
            return false
        }
        let now = clock.now
        let interval = coordinator.configuration.footprintReclaimInterval * footprintBackoff
        if let last = lastFootprintReclaim, now - last < interval { return false }
        lastFootprintReclaim = now
        footprintBackoff = min(8, footprintBackoff * 2)
        resources.reclaim(
            through: footprint >= resources.budget.hardLimitBytes ? .derivedData : .decodedMedia,
            from: .decodedMedia
        )
        return true
    }

    private func setLevel(_ next: MemoryPressureLevel) {
        guard next != level else { return }
        level = next
        coordinator.update { $0.memoryPressure = next }
    }
}
