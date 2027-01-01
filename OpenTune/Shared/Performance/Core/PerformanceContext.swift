import Foundation

/// Escalating protection level from the CPU safeguard. It rises when the app
/// keeps using too much CPU and falls back to `.normal` after calm samples.
/// `.protected` and `.emergency` pause optional work so the system watchdog
/// never has a reason to end the app.
enum CPUProtectionLevel: Int, Comparable, Codable, Sendable {
    case normal = 0
    case elevated = 1
    case protected = 2
    case emergency = 3

    static func < (lhs: CPUProtectionLevel, rhs: CPUProtectionLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct PerformanceContext: Equatable, Sendable {
    var isUserInteracting = false
    var visibleSurfaces: Set<String> = []
    var activeDownloads = 0
    var activeAudioProcessing: Set<String> = []
    var activeIntelligenceWorkloads = 0
    var pendingBackgroundOperations = 0
    var isCPUContended = false
    var cpuProtection: CPUProtectionLevel = .normal

    var hasResourceContention: Bool {
        isCPUContended || (activeDownloads > 0 && !activeAudioProcessing.isEmpty) || activeIntelligenceWorkloads > 1
    }
}
