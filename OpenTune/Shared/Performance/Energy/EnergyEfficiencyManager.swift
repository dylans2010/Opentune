import Foundation
#if canImport(UIKit)
import UIKit
#endif

struct EnergyState: Equatable, Sendable {
    var isLowPowerMode = false
    var battery = BatteryStatus()

    var allowsOpportunisticMaintenance: Bool {
        if battery.isOnExternalPower { return true }
        return !isLowPowerMode && !battery.isLow && (battery.level ?? 1) > 0.3
    }

    var prefersDeferredTransfers: Bool {
        isLowPowerMode || battery.isLow
    }
}

@MainActor
final class EnergyEfficiencyManager {
    private let coordinator: PerformanceCoordinator
    private let readEnergyState: @MainActor () -> EnergyState
    private var observers: [NSObjectProtocol] = []
    private(set) var state: EnergyState
    var onChange: (@MainActor (_ previous: EnergyState, _ current: EnergyState) -> Void)?

    init(
        coordinator: PerformanceCoordinator,
        readEnergyState: @escaping @MainActor () -> EnergyState = EnergyEfficiencyManager.systemEnergyState
    ) {
        self.coordinator = coordinator
        self.readEnergyState = readEnergyState
        state = EnergyState()
    }

    func start() {
        guard observers.isEmpty else { return }
        var names: [Notification.Name] = [.NSProcessInfoPowerStateDidChange]
        #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        names.append(UIDevice.batteryStateDidChangeNotification)
        names.append(UIDevice.batteryLevelDidChangeNotification)
        #endif
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    func refresh() {
        let next = readEnergyState()
        guard next != state else { return }
        let previous = state
        state = next
        coordinator.update {
            $0.isLowPowerMode = next.isLowPowerMode
            $0.battery = next.battery
        }
        onChange?(previous, next)
    }

    static func systemEnergyState() -> EnergyState {
        var battery = BatteryStatus()
        #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
        let device = UIDevice.current
        switch device.batteryState {
        case .unplugged: battery.charge = .unplugged
        case .charging: battery.charge = .charging
        case .full: battery.charge = .full
        case .unknown: battery.charge = .unknown
        @unknown default: battery.charge = .unknown
        }
        let level = Double(device.batteryLevel)
        battery.level = level >= 0 ? (level * 20).rounded() / 20 : nil
        #endif
        return EnergyState(isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled, battery: battery)
    }
}
