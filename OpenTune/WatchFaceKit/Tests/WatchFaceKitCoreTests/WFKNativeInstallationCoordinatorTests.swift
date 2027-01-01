import XCTest
import WatchFaceKitCore

@MainActor
private final class MockNativePreparer: WFKNativeTemplatePreparing {
    var result: WFKNativeTemplateResolution?
    var error: Error?
    var delayNanoseconds: UInt64 = 0
    var stages: [WFKNativePreparationStage] = []
    var calls = 0

    func prepare(
        presetID: String,
        device: WFKDeviceProfile?,
        onStage: @escaping @MainActor @Sendable (WFKNativePreparationStage) -> Void
    ) async throws -> WFKNativeTemplateResolution {
        calls += 1
        onStage(.resolvingTemplate)
        stages.append(.resolvingTemplate)
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        onStage(.checkingCompatibility)
        stages.append(.checkingCompatibility)
        onStage(.checkingLocalResources)
        stages.append(.checkingLocalResources)
        onStage(.downloadingTemplate(progress: 0.5))
        stages.append(.downloadingTemplate(progress: 0.5))
        onStage(.validatingTemplate)
        stages.append(.validatingTemplate)
        if let error { throw error }
        guard let result else { throw WFKError.templateUnavailable("No mock resolution configured.") }
        return result
    }
}

@MainActor
private final class MockNativeInstaller: WFKNativeFaceInstalling {
    var calls = 0
    var urls: [URL] = []
    var error: Error?
    var delayNanoseconds: UInt64 = 0

    func addWatchFace(at url: URL) async throws {
        calls += 1
        urls.append(url)
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        if let error { throw error }
    }
}

final class WFKNativeInstallationCoordinatorTests: XCTestCase {
    private let preset = "com.listenify.face.modular"
    private let se2 = WFKDeviceProfile(name: "Test SE", modelIdentifier: "Watch6,12", watchOSVersion: "10.2", isPaired: true)

    private struct ReadyFixture {
        let descriptor: WFKNativeTemplateDescriptor
        let url: URL
        let resolution: WFKNativeTemplateResolution
    }

    private func makeReadyFixture(directory: URL? = nil) throws -> ReadyFixture {
        let dir: URL
        if let directory {
            dir = directory
        } else {
            dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("wfk-coordinator-tests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let data = Data("genuine-exported-watchface-bytes".utf8)
        let fileName = "Listenify-Modular.watchface"
        let url = dir.appendingPathComponent(fileName)
        try data.write(to: url)
        let descriptor = WFKNativeTemplateDescriptor(
            id: "template.modular",
            presetID: preset,
            displayName: "Listenify Modular",
            fileName: fileName,
            fileSizeBytes: Int64(data.count),
            origin: .userImported,
            presetIDs: [preset],
            faceFamily: .modular,
            resourceVersion: 1,
            distributionSource: .userImported,
            sha256: WFKSHA256.hex(data),
            validationStatus: .validated,
            releaseStatus: .published
        )
        let resolution = WFKNativeTemplateResolution(
            presetID: preset,
            status: .ready,
            template: descriptor,
            source: .userImported,
            fileURL: url,
            issues: [],
            isInstallable: true,
            summary: "Ready for testing."
        )
        return ReadyFixture(descriptor: descriptor, url: url, resolution: resolution)
    }

    @MainActor
    private func makeCoordinator(
        preparer: MockNativePreparer,
        installer: MockNativeInstaller,
        enabled: @escaping @MainActor () -> Bool = { true }
    ) -> WFKNativeInstallationCoordinator {
        WFKNativeInstallationCoordinator(preparer: preparer, installer: installer, isFeatureEnabled: enabled)
    }

    @MainActor
    func testFullStateTransitionFlowAndInstallerInvocation() async throws {
        let fixture = try makeReadyFixture()
        defer { try? FileManager.default.removeItem(at: fixture.url.deletingLastPathComponent()) }
        let preparer = MockNativePreparer()
        preparer.result = fixture.resolution
        let installer = MockNativeInstaller()
        let coordinator = makeCoordinator(preparer: preparer, installer: installer)
        var observed: [WFKNativeInstallationState] = []
        coordinator.onStateChange = { observed.append($0) }

        let resolution = await coordinator.prepare(presetID: preset, device: se2)
        XCTAssertEqual(resolution?.status, .ready)
        XCTAssertEqual(coordinator.state, .readyToInstall)
        XCTAssertTrue(preparer.stages.contains(.resolvingTemplate))
        XCTAssertTrue(preparer.stages.contains(.checkingCompatibility))
        XCTAssertTrue(preparer.stages.contains(.checkingLocalResources))
        XCTAssertTrue(preparer.stages.contains(.downloadingTemplate(progress: 0.5)))
        XCTAssertTrue(preparer.stages.contains(.validatingTemplate))
        XCTAssertTrue(observed.contains(.readyToInstall))
        XCTAssertEqual(installer.calls, 0, "Preparing a template must never invoke the installer.")

        XCTAssertTrue(coordinator.requestInstallation())
        XCTAssertEqual(coordinator.state, .awaitingUserAction)
        XCTAssertEqual(installer.calls, 0, "Requesting installation only shows the confirmation step.")

        let finalState = await coordinator.confirmInstallation()
        XCTAssertEqual(finalState, .installationRequestSucceeded)
        XCTAssertEqual(coordinator.state, .installationRequestSucceeded)
        XCTAssertEqual(installer.calls, 1)
        XCTAssertEqual(installer.urls.first, fixture.url)
        XCTAssertNil(coordinator.lastFailure)
        XCTAssertTrue(observed.contains(.installing))
        XCTAssertTrue(observed.contains(.installationRequestSucceeded))
    }

    @MainActor
    func testConfirmWithoutRequestAndCancelRequest() async throws {
        let fixture = try makeReadyFixture()
        defer { try? FileManager.default.removeItem(at: fixture.url.deletingLastPathComponent()) }
        let preparer = MockNativePreparer()
        preparer.result = fixture.resolution
        let installer = MockNativeInstaller()
        let coordinator = makeCoordinator(preparer: preparer, installer: installer)

        XCTAssertFalse(coordinator.requestInstallation(), "Cannot request before the template is ready.")
        _ = await coordinator.prepare(presetID: preset, device: se2)
        let unconfirmedState = await coordinator.confirmInstallation()
        XCTAssertEqual(unconfirmedState, .readyToInstall)
        XCTAssertEqual(installer.calls, 0)

        XCTAssertTrue(coordinator.requestInstallation())
        coordinator.cancelInstallationRequest()
        XCTAssertEqual(coordinator.state, .readyToInstall)
        XCTAssertEqual(installer.calls, 0)
    }

    @MainActor
    func testDuplicateInstallationIsPrevented() async throws {
        let fixture = try makeReadyFixture()
        defer { try? FileManager.default.removeItem(at: fixture.url.deletingLastPathComponent()) }
        let preparer = MockNativePreparer()
        preparer.result = fixture.resolution
        let installer = MockNativeInstaller()
        installer.delayNanoseconds = 80_000_000
        let coordinator = makeCoordinator(preparer: preparer, installer: installer)

        _ = await coordinator.prepare(presetID: preset, device: se2)
        XCTAssertTrue(coordinator.requestInstallation())
        let first = Task { await coordinator.confirmInstallation() }
        try await Task.sleep(nanoseconds: 15_000_000)
        let second = await coordinator.confirmInstallation()
        XCTAssertEqual(second, .installing)
        let firstState = await first.value
        XCTAssertEqual(firstState, .installationRequestSucceeded)
        XCTAssertEqual(installer.calls, 1)
    }

    @MainActor
    func testSystemErrorMappingPreservesDomainAndCodeAndAllowsRetry() async throws {
        let fixture = try makeReadyFixture()
        defer { try? FileManager.default.removeItem(at: fixture.url.deletingLastPathComponent()) }
        let preparer = MockNativePreparer()
        preparer.result = fixture.resolution
        let installer = MockNativeInstaller()
        installer.error = WFKNativeSystemInstallError(failure: WFKNativeInstallationFailure(
            kind: .faceNotAvailable,
            detail: "ClockKit error 4",
            systemError: WFKNativeInstallationDiagnosticError(domain: "CLKWatchFaceLibraryErrorDomain", code: 4)
        ))
        let coordinator = makeCoordinator(preparer: preparer, installer: installer)

        _ = await coordinator.prepare(presetID: preset, device: se2)
        XCTAssertTrue(coordinator.requestInstallation())
        let failedState = await coordinator.confirmInstallation()
        guard case .failed(let failure) = failedState else {
            return XCTFail("Expected failed state, got \(failedState)")
        }
        XCTAssertEqual(failure.kind, .faceNotAvailable)
        XCTAssertEqual(failure.systemError?.domain, "CLKWatchFaceLibraryErrorDomain")
        XCTAssertEqual(failure.systemError?.code, 4)
        XCTAssertTrue(failure.isRetryable)
        XCTAssertEqual(coordinator.lastFailure, failure)
        XCTAssertFalse(coordinator.state.title.isEmpty)

        installer.error = nil
        let preparedAgain = await coordinator.retry()
        XCTAssertEqual(preparedAgain?.status, .ready)
        XCTAssertEqual(coordinator.state, .readyToInstall)
        XCTAssertNil(coordinator.lastFailure)
        XCTAssertEqual(preparer.calls, 2)
    }

    @MainActor
    func testPreparationIsCancelledWithoutStayingStuck() async throws {
        let fixture = try makeReadyFixture()
        defer { try? FileManager.default.removeItem(at: fixture.url.deletingLastPathComponent()) }
        let preparer = MockNativePreparer()
        preparer.result = fixture.resolution
        preparer.delayNanoseconds = 2_000_000_000
        let installer = MockNativeInstaller()
        let coordinator = makeCoordinator(preparer: preparer, installer: installer)

        let task = Task { await coordinator.prepare(presetID: preset, device: se2) }
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(coordinator.state.isPreparing)
        coordinator.cancelPreparation()
        XCTAssertEqual(coordinator.state, .cancelled)
        _ = await task.value
        XCTAssertEqual(coordinator.state, .cancelled)
        XCTAssertEqual(installer.calls, 0)

        // Retry after cancellation prepares normally.
        preparer.delayNanoseconds = 0
        let retried = await coordinator.retry()
        XCTAssertEqual(retried?.status, .ready)
        XCTAssertEqual(coordinator.state, .readyToInstall)
    }

    @MainActor
    func testFeatureFlagOffBlocksPreparationAndInstallation() async throws {
        let fixture = try makeReadyFixture()
        defer { try? FileManager.default.removeItem(at: fixture.url.deletingLastPathComponent()) }
        let preparer = MockNativePreparer()
        preparer.result = fixture.resolution
        let installer = MockNativeInstaller()
        var enabled = false
        let coordinator = makeCoordinator(preparer: preparer, installer: installer, enabled: { enabled })

        let result = await coordinator.prepare(presetID: preset, device: se2)
        XCTAssertNil(result)
        XCTAssertEqual(preparer.calls, 0)
        guard case .unsupported(let failure) = coordinator.state else {
            return XCTFail("Expected unsupported featureDisabled state, got \(coordinator.state)")
        }
        XCTAssertEqual(failure.kind, .featureDisabled)
        XCTAssertFalse(failure.isRetryable)
        XCTAssertFalse(coordinator.requestInstallation())

        enabled = true
        _ = await coordinator.prepare(presetID: preset, device: se2)
        XCTAssertEqual(coordinator.state, .readyToInstall)
        enabled = false
        XCTAssertFalse(coordinator.requestInstallation())
        XCTAssertEqual(installer.calls, 0)
    }

    @MainActor
    func testConfirmRechecksFileBeforeCallingInstaller() async throws {
        // Missing file after confirmation.
        let missingFixture = try makeReadyFixture()
        let missingDir = missingFixture.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: missingDir) }
        let preparer = MockNativePreparer()
        preparer.result = missingFixture.resolution
        let installer = MockNativeInstaller()
        let coordinator = makeCoordinator(preparer: preparer, installer: installer)
        _ = await coordinator.prepare(presetID: preset, device: se2)
        XCTAssertTrue(coordinator.requestInstallation())
        try FileManager.default.removeItem(at: missingFixture.url)
        let missingState = await coordinator.confirmInstallation()
        guard case .failed(let missingFailure) = missingState else {
            return XCTFail("Expected failure for a missing template file, got \(missingState)")
        }
        XCTAssertEqual(missingFailure.kind, .notFileURL)
        XCTAssertEqual(installer.calls, 0)

        // Tampered file after confirmation.
        let tamperedFixture = try makeReadyFixture()
        let tamperedDir = tamperedFixture.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: tamperedDir) }
        preparer.result = tamperedFixture.resolution
        _ = await coordinator.prepare(presetID: preset, device: se2)
        XCTAssertTrue(coordinator.requestInstallation())
        try Data("tampered-after-ready".utf8).write(to: tamperedFixture.url)
        let tamperedState = await coordinator.confirmInstallation()
        guard case .failed(let tamperedFailure) = tamperedState else {
            return XCTFail("Expected integrity failure for a tampered template file, got \(tamperedState)")
        }
        XCTAssertEqual(tamperedFailure.kind, .templateIntegrity)
        XCTAssertTrue(tamperedFailure.isRetryable)
        XCTAssertEqual(installer.calls, 0)
    }

    @MainActor
    func testResolutionStatusesMapToUnsupportedOrFailedStates() async throws {
        let preparer = MockNativePreparer()
        let installer = MockNativeInstaller()
        let coordinator = makeCoordinator(preparer: preparer, installer: installer)

        preparer.result = WFKNativeTemplateResolution(
            presetID: preset,
            status: .missingResource,
            template: nil,
            issues: [WFKCompatibilityIssue(kind: .nativeTemplateMissing, message: "The template file is missing on this iPhone.")],
            summary: "Missing template file."
        )
        _ = await coordinator.prepare(presetID: preset, device: se2)
        guard case .unsupported(let missingFailure) = coordinator.state else {
            return XCTFail("Expected unsupported for missing resource, got \(coordinator.state)")
        }
        XCTAssertEqual(missingFailure.kind, .templateMissing)
        XCTAssertFalse(coordinator.state.isReadyToInstall)

        preparer.result = WFKNativeTemplateResolution(
            presetID: preset,
            status: .integrityFailure,
            issues: [WFKCompatibilityIssue(kind: .templateUnavailable, message: "Checksum mismatch.")],
            summary: "Template failed verification."
        )
        _ = await coordinator.prepare(presetID: preset, device: se2)
        guard case .failed(let integrityFailure) = coordinator.state else {
            return XCTFail("Expected failed for integrity problem, got \(coordinator.state)")
        }
        XCTAssertEqual(integrityFailure.kind, .templateIntegrity)
        XCTAssertTrue(integrityFailure.isRetryable)

        preparer.result = WFKNativeTemplateResolution(
            presetID: preset,
            status: .incompatible,
            issues: [WFKCompatibilityIssue(kind: .pairedDeviceUnavailable, message: "No Apple Watch is connected.")],
            summary: "Connect an Apple Watch."
        )
        _ = await coordinator.prepare(presetID: preset, device: nil)
        guard case .unsupported(let deviceFailure) = coordinator.state else {
            return XCTFail("Expected unsupported for missing watch, got \(coordinator.state)")
        }
        XCTAssertEqual(deviceFailure.kind, .noPairedWatch)

        preparer.result = WFKNativeTemplateResolution(
            presetID: preset,
            status: .downloadRequired,
            template: nil,
            source: .remote,
            summary: "Download required."
        )
        _ = await coordinator.prepare(presetID: preset, device: se2)
        guard case .unsupported(let downloadFailure) = coordinator.state else {
            return XCTFail("Expected unsupported for undownloaded template, got \(coordinator.state)")
        }
        XCTAssertEqual(downloadFailure.kind, .templateMissing)
        XCTAssertEqual(installer.calls, 0)
    }

    @MainActor
    func testPreparationThrowIsMappedToRecoverableFailure() async throws {
        let preparer = MockNativePreparer()
        preparer.error = URLError(.notConnectedToInternet)
        let installer = MockNativeInstaller()
        let coordinator = makeCoordinator(preparer: preparer, installer: installer)

        let result = await coordinator.prepare(presetID: preset, device: se2)
        XCTAssertNil(result)
        guard case .failed(let failure) = coordinator.state else {
            return XCTFail("Expected failed state, got \(coordinator.state)")
        }
        XCTAssertEqual(failure.kind, .network)
        XCTAssertTrue(failure.isRetryable)
        XCTAssertEqual(failure.systemError?.domain, NSURLErrorDomain)
        XCTAssertEqual(failure.systemError?.code, URLError.Code.notConnectedToInternet.rawValue)
        XCTAssertEqual(installer.calls, 0)
    }

    @MainActor
    func testResetClearsResolutionAndState() async throws {
        let fixture = try makeReadyFixture()
        defer { try? FileManager.default.removeItem(at: fixture.url.deletingLastPathComponent()) }
        let preparer = MockNativePreparer()
        preparer.result = fixture.resolution
        let installer = MockNativeInstaller()
        let coordinator = makeCoordinator(preparer: preparer, installer: installer)
        _ = await coordinator.prepare(presetID: preset, device: se2)
        XCTAssertEqual(coordinator.state, .readyToInstall)
        coordinator.reset()
        XCTAssertEqual(coordinator.state, .idle)
        XCTAssertNil(coordinator.resolution)
        XCTAssertNil(coordinator.lastFailure)
    }

    func testFailureMappingFromDocumentedErrorsAndCancellation() {
        let cancelled = WFKNativeInstallationFailure.from(CancellationError())
        XCTAssertEqual(cancelled.kind, .cancelled)
        XCTAssertFalse(cancelled.isRetryable)

        let network = WFKNativeInstallationFailure.from(URLError(.timedOut))
        XCTAssertEqual(network.kind, .network)
        XCTAssertTrue(network.isRetryable)
        XCTAssertEqual(network.systemError?.domain, NSURLErrorDomain)

        XCTAssertEqual(WFKNativeInstallationFailure.from(WFKError.templateIntegrityMismatch("bad")).kind, .templateIntegrity)
        XCTAssertEqual(WFKNativeInstallationFailure.from(WFKError.templateUnavailable("gone")).kind, .templateMissing)
        XCTAssertEqual(WFKNativeInstallationFailure.from(WFKError.templateDownloadFailed("http")).kind, .downloadFailed)
        XCTAssertEqual(WFKNativeInstallationFailure.from(WFKError.insufficientStorage(requiredBytes: 10, availableBytes: 1)).kind, .storage)
        XCTAssertEqual(WFKNativeInstallationFailure.from(WFKError.unavailablePairedDevice).kind, .noPairedWatch)
        XCTAssertEqual(WFKNativeInstallationFailure.from(WFKError.unsupportedDistributionConfiguration("test")).kind, .unsupportedDistribution)
        XCTAssertEqual(WFKNativeInstallationFailure.from(WFKError.featureDisabled).kind, .featureDisabled)
        XCTAssertEqual(WFKNativeInstallationFailure.from(WFKError.installationCancelled).kind, .cancelled)

        let kinds: [WFKNativeInstallationFailureKind] = [.invalidFile, .permissionDenied, .faceNotAvailable, .notFileURL]
        for kind in kinds {
            let failure = WFKNativeInstallationFailure(kind: kind)
            XCTAssertFalse(failure.title.isEmpty)
            XCTAssertFalse(failure.message.isEmpty)
            XCTAssertTrue(failure.isRetryable)
            XCTAssertEqual(failure.primaryActionTitle, "Try Again")
        }
    }
}
