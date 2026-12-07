import AEFoundation
import AEIntelligence
import AEDSP
import Foundation

/// Everything the governor is allowed to consider. No hidden sensor access.
public struct AEGovernorSnapshot: Codable, Sendable, Hashable {
    public enum Thermal: String, Codable, Sendable, CaseIterable, Hashable {
        case nominal
        case fair
        case serious
        case critical
    }

    public var thermal: Thermal
    public var isLowPowerMode: Bool
    public var batteryLevel: Double?
    public var isCharging: Bool
    public var freeDiskBytes: Int64?
    public var chargingOnly: Bool
    public var backgroundProcessingAllowed: Bool

    public init(
        thermal: Thermal = .nominal,
        isLowPowerMode: Bool = false,
        batteryLevel: Double? = nil,
        isCharging: Bool = true,
        freeDiskBytes: Int64? = nil,
        chargingOnly: Bool = false,
        backgroundProcessingAllowed: Bool = true
    ) {
        self.thermal = thermal
        self.isLowPowerMode = isLowPowerMode
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
        self.freeDiskBytes = freeDiskBytes
        self.chargingOnly = chargingOnly
        self.backgroundProcessingAllowed = backgroundProcessingAllowed
    }

    public static let unrestricted = AEGovernorSnapshot()
}

/// The scheduler's decision for one job class.
public struct AEGovernorDecision: Codable, Sendable, Hashable {
    public enum Action: String, Codable, Sendable, Hashable {
        case run
        case deferred
        case stop
    }

    public var action: Action
    public var allowsHeavyWork: Bool
    public var reasons: [String]

    public init(action: Action, allowsHeavyWork: Bool, reasons: [String]) {
        self.action = action
        self.allowsHeavyWork = allowsHeavyWork
        self.reasons = reasons
    }

    public var summary: String {
        reasons.isEmpty ? action.rawValue : "\(action.rawValue): \(reasons.joined(separator: " "))"
    }
}

/// Thermal, battery and storage governor for background analysis and stem work.
public enum ThermalPowerPolicy {
    /// Cache writes stop below this free-space floor.
    public static let minimumFreeDiskBytes: Int64 = 1_000_000_000
    /// Background work is deferred below this battery level when unplugged.
    public static let minimumBatteryLevel = 0.20

    public static func decide(snapshot: AEGovernorSnapshot) -> AEGovernorDecision {
        var reasons: [String] = []

        if let free = snapshot.freeDiskBytes, free < minimumFreeDiskBytes {
            return AEGovernorDecision(
                action: .stop,
                allowsHeavyWork: false,
                reasons: ["Free disk space is below the 1 GB safety floor; cache writes are halted."]
            )
        }

        if snapshot.thermal == .critical {
            return AEGovernorDecision(
                action: .stop,
                allowsHeavyWork: false,
                reasons: ["Thermal state is critical; background work is stopped until the device cools."]
            )
        }

        if snapshot.chargingOnly && !snapshot.isCharging {
            reasons.append("Charging-only mode is enabled and the device is on battery.")
        }

        if let level = snapshot.batteryLevel, !snapshot.isCharging, level < minimumBatteryLevel {
            reasons.append("Battery is below 20%; heavy work is deferred.")
        }

        if snapshot.isLowPowerMode {
            reasons.append("Low Power Mode is enabled.")
        }

        if snapshot.thermal == .serious {
            reasons.append("Thermal state is serious; only light work may run.")
        }

        if !snapshot.backgroundProcessingAllowed {
            reasons.append("Background processing is disabled by the user.")
        }

        let heavyBlocked = snapshot.thermal == .serious
            || snapshot.isLowPowerMode
            || snapshot.chargingOnly && !snapshot.isCharging
            || (snapshot.batteryLevel.map { !snapshot.isCharging && $0 < minimumBatteryLevel } ?? false)

        if !snapshot.backgroundProcessingAllowed {
            return AEGovernorDecision(action: .deferred, allowsHeavyWork: false, reasons: reasons)
        }

        if heavyBlocked {
            return AEGovernorDecision(action: .deferred, allowsHeavyWork: false, reasons: reasons)
        }

        if snapshot.thermal == .fair {
            reasons.append("Thermal state is fair; concurrency is reduced.")
        }

        return AEGovernorDecision(action: .run, allowsHeavyWork: true, reasons: reasons)
    }

    /// Maps a `ProcessInfo` thermal state string without importing Foundation's enum everywhere.
    public static func thermalState(rawValue: Int) -> AEGovernorSnapshot.Thermal {
        switch rawValue {
        case 1: .fair
        case 2: .serious
        case 3: .critical
        default: .nominal
        }
    }
}
