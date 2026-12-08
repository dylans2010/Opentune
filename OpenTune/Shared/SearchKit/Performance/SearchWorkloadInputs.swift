import Foundation

struct SearchWorkloadInputs: Hashable, Sendable {
    var thermalLevel: Int
    var isLowPowerMode: Bool
    var memoryPressure: Int
    var isForeground: Bool
    var isAudioPlaying: Bool
    var isNetworkConstrained: Bool
    var isIndexing: Bool

    init(
        thermalLevel: Int = 0,
        isLowPowerMode: Bool = false,
        memoryPressure: Int = 0,
        isForeground: Bool = true,
        isAudioPlaying: Bool = false,
        isNetworkConstrained: Bool = false,
        isIndexing: Bool = false
    ) {
        self.thermalLevel = min(max(thermalLevel, 0), 3)
        self.isLowPowerMode = isLowPowerMode
        self.memoryPressure = min(max(memoryPressure, 0), 2)
        self.isForeground = isForeground
        self.isAudioPlaying = isAudioPlaying
        self.isNetworkConstrained = isNetworkConstrained
        self.isIndexing = isIndexing
    }

    static let standard = SearchWorkloadInputs()

    var isThermallyConstrained: Bool { thermalLevel >= 2 }
    var isCritical: Bool { thermalLevel >= 3 || memoryPressure >= 2 }
    var isConstrained: Bool { isThermallyConstrained || memoryPressure >= 1 || isLowPowerMode }
}
