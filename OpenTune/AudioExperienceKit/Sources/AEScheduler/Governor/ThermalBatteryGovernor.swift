import Foundation
import AEFoundation
import AEOptimization

/// Reads the real thermal/power/disk state and asks the optimization tier for a decision.
///
/// The snapshot can be injected for tests and for deterministic background scheduling.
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

    /// Reads `ProcessInfo` thermal state and Low Power Mode, plus free disk space.
    ///
    /// Battery level is only available on iOS without extra entitlements, so it stays optional and
    /// the policy treats an unknown battery conservatively only when charging-only is requested.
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

    /// Battery level requires host-enabled monitoring; the SDK never toggles `UIDevice` state on its
    /// own, so an unread level is reported as unknown instead of guessed.
    private static func currentBatteryLevel() -> Double? { nil }

    /// Without a readable battery state we assume external power. Charging-only scheduling is still
    /// enforced explicitly through the configuration flag, so this cannot hide a real constraint.
    private static func isCurrentlyCharging() -> Bool { true }
}
