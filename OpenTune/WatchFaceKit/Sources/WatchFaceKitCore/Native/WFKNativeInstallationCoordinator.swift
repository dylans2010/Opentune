import Foundation

/// Progress stages reported while Listenify prepares a native template. The
/// coordinator maps each stage to the matching installation state.
public enum WFKNativePreparationStage: Equatable, Sendable {
    case resolvingTemplate
    case checkingCompatibility
    case checkingLocalResources
    case downloadingTemplate(progress: Double?)
    case validatingTemplate

    public var state: WFKNativeInstallationState {
        switch self {
        case .resolvingTemplate: return .resolvingTemplate
        case .checkingCompatibility: return .checkingCompatibility
        case .checkingLocalResources: return .checkingLocalResources
        case .downloadingTemplate(let progress): return .downloadingTemplate(progress: progress)
        case .validatingTemplate: return .validatingTemplate
        }
    }
}

/// Injected preparation service. The platform template manager resolves,
/// downloads when needed, verifies and caches the template.
@MainActor
public protocol WFKNativeTemplatePreparing: Sendable {
    func prepare(
        presetID: String,
        device: WFKDeviceProfile?,
        onStage: @escaping @MainActor @Sendable (WFKNativePreparationStage) -> Void
    ) async throws -> WFKNativeTemplateResolution
}

/// Injected installation API. Production uses `CLKWatchFaceLibrary`
/// (`addWatchFace(at:)`) from ClockKit; tests use a mock so state transitions
/// can be checked without claiming that an Apple Watch accepted a file.
public protocol WFKNativeFaceInstalling: Sendable {
    func addWatchFace(at url: URL) async throws
}

/// State machine that prepares a template and performs the documented ClockKit
/// installation request only after the user explicitly confirms.
///
/// The coordinator verifies before calling the installer:
/// - the feature flag is on;
/// - the resolution is `.ready` with a local file URL and descriptor;
/// - the file exists and is readable;
/// - the resource still passes checksum validation;
/// - the stored device profile is still compatible;
/// - no other installation request is running.
@MainActor
public final class WFKNativeInstallationCoordinator {
    public private(set) var state: WFKNativeInstallationState = .idle
    public private(set) var resolution: WFKNativeTemplateResolution?
    public private(set) var lastFailure: WFKNativeInstallationFailure?
    /// Called on every state transition. Always on the main actor.
    public var onStateChange: (@MainActor (WFKNativeInstallationState) -> Void)?

    private let preparer: any WFKNativeTemplatePreparing
    private let installer: any WFKNativeFaceInstalling
    private let isFeatureEnabled: @MainActor () -> Bool
    private let now: () -> Date

    private var presetID: String?
    private var device: WFKDeviceProfile?
    private var preparationID: UUID?
    private var prepareTask: Task<WFKNativeTemplateResolution, Error>?
    private var installationInFlight = false

    public init(
        preparer: any WFKNativeTemplatePreparing,
        installer: any WFKNativeFaceInstalling,
        isFeatureEnabled: @escaping @MainActor () -> Bool = { true },
        now: @escaping () -> Date = Date.init
    ) {
        self.preparer = preparer
        self.installer = installer
        self.isFeatureEnabled = isFeatureEnabled
        self.now = now
    }

    // MARK: Preparation

    /// Resolves, downloads and validates the template for a preset. Safe to
    /// call again to retry or to refresh after a network recovery. Concurrent
    /// calls supersede the previous preparation cleanly.
    @discardableResult
    public func prepare(presetID: String, device: WFKDeviceProfile?) async -> WFKNativeTemplateResolution? {
        guard !installationInFlight else { return resolution }
        let id = UUID()
        preparationID = id
        prepareTask?.cancel()
        self.presetID = presetID
        self.device = device
        lastFailure = nil

        guard isFeatureEnabled() else {
            preparationID = nil
            let failure = WFKNativeInstallationFailure(kind: .featureDisabled, occurredAt: now())
            lastFailure = failure
            transition(.unsupported(failure))
            return nil
        }

        transition(.resolvingTemplate)
        let preparer = self.preparer
        let task = Task { [weak self] () throws -> WFKNativeTemplateResolution in
            try await preparer.prepare(presetID: presetID, device: device) { [weak self] stage in
                self?.handle(stage: stage, preparationID: id)
            }
        }
        prepareTask = task

        do {
            let result = try await task.value
            guard preparationID == id, !installationInFlight else { return resolution }
            preparationID = nil
            prepareTask = nil
            resolution = result
            apply(result)
            return result
        } catch {
            guard preparationID == id, !installationInFlight else { return resolution }
            preparationID = nil
            prepareTask = nil
            if error is CancellationError || Task.isCancelled {
                transition(.cancelled)
                return resolution
            }
            let failure = WFKNativeInstallationFailure.from(error, at: now())
            lastFailure = failure
            if failure.kind == .cancelled {
                transition(.cancelled)
            } else {
                transition(.failed(failure))
            }
            return resolution
        }
    }

    /// Cancels an in-flight preparation (for example a template download).
    public func cancelPreparation() {
        guard state.isPreparing else { return }
        preparationID = nil
        prepareTask?.cancel()
        prepareTask = nil
        transition(.cancelled)
    }

    /// Clears the current result and returns to `.idle`.
    public func reset() {
        guard !installationInFlight else { return }
        preparationID = nil
        prepareTask?.cancel()
        prepareTask = nil
        resolution = nil
        lastFailure = nil
        transition(.idle)
    }

    /// Repeats preparation with the last preset and device.
    @discardableResult
    public func retry() async -> WFKNativeTemplateResolution? {
        guard let presetID else { return nil }
        return await prepare(presetID: presetID, device: device)
    }

    /// Refreshes the device profile used for compatibility re-checks.
    public func updateDevice(_ device: WFKDeviceProfile?) {
        self.device = device
    }

    // MARK: Installation request

    /// The user tapped Add to Apple Watch. Moves to `.awaitingUserAction` so
    /// the screen can show what the native face includes before calling ClockKit.
    @discardableResult
    public func requestInstallation() -> Bool {
        guard isFeatureEnabled() else {
            let failure = WFKNativeInstallationFailure(kind: .featureDisabled, occurredAt: now())
            lastFailure = failure
            transition(.unsupported(failure))
            return false
        }
        guard !installationInFlight,
              state == .readyToInstall,
              let resolution,
              resolution.isInstallable,
              resolution.template != nil,
              resolution.fileURL != nil else {
            return false
        }
        transition(.awaitingUserAction)
        return true
    }

    /// The user dismissed the confirmation sheet. Nothing is installed.
    public func cancelInstallationRequest() {
        guard state == .awaitingUserAction, !installationInFlight else { return }
        transition(.readyToInstall)
    }

    /// The user explicitly confirmed the installation. Re-checks the local
    /// resource and device, then calls the injected ClockKit installer.
    /// Success means Apple's library finished the add-face request; Listenify
    /// cannot confirm which face is active.
    @discardableResult
    public func confirmInstallation() async -> WFKNativeInstallationState {
        guard state == .awaitingUserAction else { return state }
        guard !installationInFlight else {
            let failure = WFKNativeInstallationFailure(kind: .alreadyInProgress, occurredAt: now())
            lastFailure = failure
            return state
        }
        guard isFeatureEnabled() else {
            let failure = WFKNativeInstallationFailure(kind: .featureDisabled, occurredAt: now())
            lastFailure = failure
            transition(.failed(failure))
            return state
        }
        guard let resolution,
              resolution.isInstallable,
              let descriptor = resolution.template,
              let url = resolution.fileURL else {
            let failure = WFKNativeInstallationFailure(
                kind: .notFileURL,
                detail: "No resolved template file URL was available at installation time.",
                occurredAt: now()
            )
            lastFailure = failure
            transition(.failed(failure))
            return state
        }
        guard FileManager.default.fileExists(atPath: url.path),
              FileManager.default.isReadableFile(atPath: url.path) else {
            let failure = WFKNativeInstallationFailure(
                kind: .notFileURL,
                detail: "The template file was missing or unreadable at installation time.",
                occurredAt: now()
            )
            lastFailure = failure
            transition(.failed(failure))
            return state
        }
        let report = WFKNativeTemplateValidator.inspect(descriptor: descriptor, fileURL: url)
        guard report.status == .validated else {
            let failure = WFKNativeInstallationFailure(
                kind: .templateIntegrity,
                detail: "Re-validation before installation reported \(report.status.rawValue).",
                occurredAt: now()
            )
            lastFailure = failure
            transition(.failed(failure))
            return state
        }
        let compatibility = WFKCompatibilityEngine.evaluateNativeTemplate(descriptor, device: device)
        guard compatibility.isCompatible else {
            let failure = WFKNativeInstallationFailure(
                kind: failureKind(for: compatibility.issues),
                detail: compatibility.summary,
                occurredAt: now()
            )
            lastFailure = failure
            transition(.failed(failure))
            return state
        }

        installationInFlight = true
        transition(.installing)
        do {
            try await installer.addWatchFace(at: url)
            installationInFlight = false
            lastFailure = nil
            transition(.installationRequestSucceeded)
        } catch {
            installationInFlight = false
            let failure = WFKNativeInstallationFailure.from(error, at: now())
            lastFailure = failure
            if failure.kind == .cancelled {
                transition(.cancelled)
            } else {
                transition(.failed(failure))
            }
        }
        return state
    }

    // MARK: Private

    private func handle(stage: WFKNativePreparationStage, preparationID id: UUID) {
        guard preparationID == id, !installationInFlight, state.isPreparing else { return }
        transition(stage.state)
    }

    private func apply(_ result: WFKNativeTemplateResolution) {
        switch result.status {
        case .ready:
            if result.isInstallable, result.fileURL != nil, result.template != nil {
                transition(.readyToInstall)
            } else {
                recordUnsupported(.templateMissing, detail: result.summary)
            }
        case .downloadRequired:
            recordUnsupported(.templateMissing, detail: result.summary)
        case .missingResource:
            recordUnsupported(.templateMissing, detail: result.summary)
        case .integrityFailure:
            let failure = WFKNativeInstallationFailure(
                kind: .templateIntegrity,
                detail: result.summary,
                isRetryable: true,
                occurredAt: now()
            )
            lastFailure = failure
            transition(.failed(failure))
        case .incompatible:
            recordUnsupported(failureKind(for: result.issues), detail: result.summary)
        case .revoked, .unsupported:
            recordUnsupported(.noCompatibleTemplate, detail: result.summary)
        }
    }

    private func recordUnsupported(_ kind: WFKNativeInstallationFailureKind, detail: String?) {
        let failure = WFKNativeInstallationFailure(kind: kind, detail: detail, occurredAt: now())
        lastFailure = failure
        transition(.unsupported(failure))
    }

    private func failureKind(for issues: [WFKCompatibilityIssue]) -> WFKNativeInstallationFailureKind {
        let kinds = Set(issues.map(\.kind))
        if kinds.contains(.pairedDeviceUnavailable) { return .noPairedWatch }
        if kinds.contains(.watchOSVersion) || kinds.contains(.watchModel) { return .watchUnsupported }
        if kinds.contains(.nativeTemplateMissing) || kinds.contains(.templateUnavailable) { return .templateMissing }
        return .noCompatibleTemplate
    }

    private func transition(_ newState: WFKNativeInstallationState) {
        state = newState
        if let failure = newState.failure {
            lastFailure = failure
        }
        onStateChange?(newState)
    }
}
