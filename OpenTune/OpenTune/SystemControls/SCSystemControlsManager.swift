import Foundation
import OpenTuneCore

@available(iOS 27.0, *)
@MainActor
final class SCAppControlExecutor: SCControlExecuting {
    private let coordinator: SCPlaybackCoordinator
    private let siri: SiriManager

    init(player: Player, library: Library, siri: SiriManager) {
        coordinator = SCPlaybackCoordinator(player: player, library: library, siri: siri)
        self.siri = siri
    }

    func performControl(_ request: SCControlRequest) async throws {
        try await siri.run("SystemControls.\(request.action.rawValue)") { _ in
            try await coordinator.perform(request)
        }
    }

    func setControlValue(_ action: SCToggleAction, value: Bool) async throws {
        try await siri.run("SystemControls.toggle.\(action.rawValue)") { _ in
            try await coordinator.setValue(action, value: value)
        }
    }
}

@MainActor
final class SCSystemControlsManager {
    static let shared = SCSystemControlsManager()

    private var executorStorage: AnyObject?
    private var didAttach = false

    private init() {}

    var isRuntimeAvailable: Bool {
        guard FeatureFlags.isEnabled(FeatureFlags.systemControls),
              FeatureFlags.isEnabled(FeatureFlags.appIntents) else { return false }
        if #available(iOS 27.0, *) { return true }
        return false
    }

    func attach(player: Player, library: Library, siri: SiriManager) {
        guard !didAttach else { return }
        didAttach = true
        SCControlConfigurationProvider.shared.attach(player: player, library: library, siri: siri)
        guard isRuntimeAvailable else { return }
        if #available(iOS 27.0, *) {
            let executor = SCAppControlExecutor(player: player, library: library, siri: siri)
            executorStorage = executor
            SCIntentExecutor.shared.register(executor)
        }
    }
}
