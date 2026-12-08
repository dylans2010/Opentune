import Foundation

enum WorkloadPriority: Int, CaseIterable, Comparable, Codable, Sendable {
    case critical = 0
    case high
    case normal
    case low
    case discretionary

    static func < (lhs: WorkloadPriority, rhs: WorkloadPriority) -> Bool { lhs.rawValue < rhs.rawValue }

    var taskPriority: TaskPriority {
        switch self {
        case .critical, .high: .userInitiated
        case .normal: .medium
        case .low: .utility
        case .discretionary: .background
        }
    }
}

enum ThermalLevel: Int, CaseIterable, Comparable, Codable, Sendable {
    case nominal = 0
    case fair
    case serious
    case critical

    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .serious
        }
    }

    static func < (lhs: ThermalLevel, rhs: ThermalLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    var lower: ThermalLevel { ThermalLevel(rawValue: rawValue - 1) ?? .nominal }
}

enum ThermalTrend: String, Codable, Sendable {
    case rising
    case stable
    case falling
}

enum ResourceProfile: String, CaseIterable, Codable, Sendable {
    case maximumPerformance
    case balanced
    case energyEfficient
    case thermalProtection
    case essentialOperations
}

enum ApplicationPhase: String, Codable, Sendable {
    case launching
    case active
    case inactive
    case background
}

enum LifecycleCondition: String, Codable, Sendable {
    case launching
    case foregroundInteractive
    case foregroundIdle
    case foregroundPlayback
    case backgroundPlayback
    case backgroundIdle
}

enum MemoryPressureLevel: Int, Comparable, Codable, Sendable {
    case normal = 0
    case warning
    case critical

    static func < (lhs: MemoryPressureLevel, rhs: MemoryPressureLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

enum StorageLevel: Int, Comparable, Codable, Sendable {
    case normal = 0
    case low
    case critical

    static func < (lhs: StorageLevel, rhs: StorageLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct BatteryStatus: Equatable, Codable, Sendable {
    enum Charge: String, Codable, Sendable {
        case unknown
        case unplugged
        case charging
        case full
    }

    var charge: Charge = .unknown
    var level: Double?

    var isOnExternalPower: Bool { charge == .charging || charge == .full }
    var isLow: Bool { charge == .unplugged && (level ?? 1) <= 0.2 }
}

struct NetworkConditions: Equatable, Codable, Sendable {
    var isOnline = true
    var isExpensive = false
    var isConstrained = false

    var allowsSpeculativeTransfers: Bool { isOnline && !isExpensive && !isConstrained }
}

struct PerformanceState: Equatable, Sendable {
    var phase: ApplicationPhase = .launching
    var isScreenLocked = false
    var isUserIdle = false
    var isPlaying = false
    var isPlaybackStarting = false
    var thermal: ThermalLevel = .nominal
    var thermalTrend: ThermalTrend = .stable
    var isLowPowerMode = false
    var battery = BatteryStatus()
    var memoryPressure: MemoryPressureLevel = .normal
    var storage: StorageLevel = .normal
    var network = NetworkConditions()
    var prefersReducedMotion = false
    var context = PerformanceContext()
    var capabilities = DeviceCapabilities.unknown

    var lifecycle: LifecycleCondition {
        switch phase {
        case .launching:
            return .launching
        case .background:
            return isPlaying ? .backgroundPlayback : .backgroundIdle
        case .active, .inactive:
            if isPlaying { return .foregroundPlayback }
            return isUserIdle ? .foregroundIdle : .foregroundInteractive
        }
    }

    var isForeground: Bool { phase == .active || phase == .inactive || phase == .launching }
}
