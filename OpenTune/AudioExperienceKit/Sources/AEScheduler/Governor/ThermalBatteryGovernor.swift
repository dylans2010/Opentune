import Foundation
import AEFoundation
import AEOptimization

public struct ThermalBatteryGovernor: Sendable {
    private let override: AEGovernorSnapshot?

    public init(snapshot: AEGovernorSnapshot? = nil) {
        override = snapshot
    }

    public func snapshot() -> AEGovernorSnapshot {
        override ?? Self.currentSnapshot()
    }

    public func decision() -> AEGovernorDecision {
        ThermalPowerPolicy.decide(snapshot: snapshot())
    }

    public static func currentSnapshot(now: Date = Date()) -> AEGovernorSnapshot {
        let info = ProcessInfo.processInfo
        let thermal = ThermalPowerPolicy.thermalState(rawValue: info.thermalState.rawValue)
        return AEGovernorSnapshot(
            thermal: thermal,
            isLowPowerMode: info.isLowPowerModeEnabled,
            batteryLevel: currentBatteryLevel(),
            isCharging: isCurrentlyCharging(),
            freeDiskBytes: freeDiskBytes(),
            chargingOnly: false,
            backgroundProcessingAllowed: true
        )
    }

    public static func freeDiskBytes() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let capacity = values.volumeAvailableCapacityForImportantUsage
        else {
            return nil
        }
        return Int64(capacity)
    }

    private static func currentBatteryLevel() -> Double? { nil }

    private static func isCurrentlyCharging() -> Bool { true }
}
