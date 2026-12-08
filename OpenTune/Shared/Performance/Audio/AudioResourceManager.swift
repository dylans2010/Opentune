import Foundation

enum AudioEngineRole: String, Sendable {
    case musicPlayback
    case streamPlayback
    case preview
    case transitionPreview
    case interfaceSound
    case voice
    case offlineRender
}

enum OptionalAudioWork: String, Sendable {
    case trackAnalysis
    case vocalSeparation
    case hapticAnalysis
    case transitionRendering
    case experienceProcessing
}

@MainActor
final class AudioResourceManager {
    private let coordinator: PerformanceCoordinator
    private var engines: [String: AudioEngineRole] = [:]
    private(set) var peakConcurrentEngines = 0
    var onCompetingPlaybackEngines: (@MainActor (_ engines: [String]) -> Void)?

    init(coordinator: PerformanceCoordinator) {
        self.coordinator = coordinator
    }

    var activeEngines: [String: AudioEngineRole] { engines }

    func engineDidStart(_ id: String, role: AudioEngineRole) {
        guard engines[id] != role else { return }
        engines[id] = role
        peakConcurrentEngines = max(peakConcurrentEngines, engines.count)
        let music = engines.filter { $0.value == .musicPlayback }.keys.sorted()
        if music.count > 1 { onCompetingPlaybackEngines?(music) }
    }

    func engineDidStop(_ id: String) {
        engines[id] = nil
    }

    func allows(_ work: OptionalAudioWork, userInitiated: Bool = false) -> Bool {
        let policy = coordinator.policy
        if userInitiated { return policy.profile != .essentialOperations }
        switch work {
        case .trackAnalysis, .hapticAnalysis:
            return policy.allowsLibraryIndexing
        case .vocalSeparation:
            return policy.allowsVocalSeparation && policy.admits(.low)
        case .transitionRendering:
            return policy.thermal < .critical
        case .experienceProcessing:
            return policy.allowsLibraryIndexing && policy.intelligenceConcurrency > 0
        }
    }

    func processingDidBegin(_ work: OptionalAudioWork) {
        guard !coordinator.state.context.activeAudioProcessing.contains(work.rawValue) else { return }
        coordinator.update { $0.context.activeAudioProcessing.insert(work.rawValue) }
    }

    func processingDidEnd(_ work: OptionalAudioWork) {
        guard coordinator.state.context.activeAudioProcessing.contains(work.rawValue) else { return }
        coordinator.update { $0.context.activeAudioProcessing.remove(work.rawValue) }
    }
}
