import Foundation
import WatchFaceKitCore
import Combine

/// Observable wrapper around `WFKNativeInstallationCoordinator` for SwiftUI.
/// It injects the production template manager and the documented ClockKit
/// installer (`WFKClockKitWatchFaceInstaller`). Tests construct the coordinator
/// directly with a mock installer instead.
@MainActor
public final class WFKNativeInstallationModel: ObservableObject {
    @Published public private(set) var state: WFKNativeInstallationState = .idle
    @Published public private(set) var resolution: WFKNativeTemplateResolution?
    @Published public private(set) var lastFailure: WFKNativeInstallationFailure?
    @Published public private(set) var diagnostics: WFKNativeInstallationDiagnosticsSnapshot?

    public let presetID: String
    public let coordinator: WFKNativeInstallationCoordinator
    public let templates: WFKNativeTemplateManager
    private let deviceProvider: @MainActor () -> WFKDeviceProfile?
    private var started = false

    public init(
        presetID: String,
        templates: WFKNativeTemplateManager = .shared,
        installer: any WFKNativeFaceInstalling = WFKClockKitWatchFaceInstaller(),
        deviceProvider: @escaping @MainActor () -> WFKDeviceProfile? = { WFKDeviceManager.shared.connectedWatch },
        isFeatureEnabled: @escaping @MainActor () -> Bool = { WFKManager.shared.featureEnabled }
    ) {
        self.presetID = presetID
        self.templates = templates
        self.deviceProvider = deviceProvider
        let coordinator = WFKNativeInstallationCoordinator(
            preparer: templates,
            installer: installer,
            isFeatureEnabled: isFeatureEnabled
        )
        self.coordinator = coordinator
        coordinator.onStateChange = { [weak self] newState in
            self?.state = newState
            self?.syncFromCoordinator()
        }
    }

    public var device: WFKDeviceProfile? { deviceProvider() }

    /// Starts preparation once when the screen appears.
    public func prepareIfNeeded() async {
        guard !started else { return }
        started = true
        await prepare()
    }

    /// Resolves, downloads when needed, verifies and updates readiness.
    public func prepare() async {
        await templates.start()
        let result = await coordinator.prepare(presetID: presetID, device: deviceProvider())
        resolution = coordinator.resolution ?? result
        syncFromCoordinator()
    }

    /// Retries preparation after a recoverable error or after importing.
    public func retry() async {
        await prepare()
    }

    /// The user tapped Add to Apple Watch. Shows the confirmation step.
    @discardableResult
    public func requestInstallation() -> Bool {
        coordinator.requestInstallation()
    }

    public func cancelRequest() {
        coordinator.cancelInstallationRequest()
    }

    /// Performs the documented ClockKit installation request after explicit
    /// confirmation. Re-checks the local file and device first.
    public func confirmInstallation() async {
        _ = await coordinator.confirmInstallation()
        syncFromCoordinator()
    }

    public func cancelPreparation() {
        coordinator.cancelPreparation()
        syncFromCoordinator()
    }

    public func reset() {
        coordinator.reset()
        syncFromCoordinator()
    }

    public func refreshDiagnostics() {
        diagnostics = templates.diagnostics(presetID: presetID, state: state, device: deviceProvider())
    }

    public func alternativeTemplates() -> [WFKNativeTemplateCandidateEvaluation] {
        templates.alternativeCandidates(for: presetID, device: deviceProvider())
    }

    private func syncFromCoordinator() {
        state = coordinator.state
        if let resolution = coordinator.resolution {
            self.resolution = resolution
        }
        lastFailure = coordinator.lastFailure
        refreshDiagnostics()
    }
}
