import Foundation

struct PerformanceContext: Equatable, Sendable {
    var isUserInteracting = false
    var visibleSurfaces: Set<String> = []
    var activeDownloads = 0
    var activeAudioProcessing: Set<String> = []
    var activeIntelligenceWorkloads = 0
    var pendingBackgroundOperations = 0
    var isCPUContended = false

    var hasResourceContention: Bool {
        isCPUContended || (activeDownloads > 0 && !activeAudioProcessing.isEmpty) || activeIntelligenceWorkloads > 1
    }
}
