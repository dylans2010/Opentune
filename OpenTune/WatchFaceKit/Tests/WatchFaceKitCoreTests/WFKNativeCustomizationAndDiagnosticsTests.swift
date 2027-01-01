import XCTest
import WatchFaceKitCore

final class WFKNativeCustomizationAndDiagnosticsTests: XCTestCase {
    private let preset = "com.listenify.face.modular"
    private let se2 = WFKDeviceProfile(name: "Test SE", modelIdentifier: "Watch6,12", watchOSVersion: "10.2", isPaired: true)

    private func descriptor(
        family: WFKNativeFaceFamily,
        capabilities: [WFKNativeCustomizationCapability] = [],
        complications: [WFKComplicationFamily] = [],
        restrictions: WFKNativeTemplateRestrictions = WFKNativeTemplateRestrictions()
    ) -> WFKNativeTemplateDescriptor {
        WFKNativeTemplateDescriptor(
            id: "template.\(family.rawValue)",
            presetID: preset,
            displayName: "Listenify \(family.title)",
            fileName: "Listenify-\(family.rawValue).watchface",
            fileSizeBytes: 128,
            origin: .userImported,
            presetIDs: [preset],
            faceFamily: family,
            resourceVersion: 1,
            supportedComplicationFamilies: complications,
            distributionSource: .userImported,
            sha256: String(repeating: "a", count: 64),
            customizationCapabilities: capabilities,
            validationStatus: .validated,
            restrictions: restrictions
        )
    }

    func testPhotosFamilyClassificationDefaults() {
        let photos = descriptor(family: .photos)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .artworkSelection, descriptor: photos).support, .manualWatchApp)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .artworkCropping, descriptor: photos).support, .manualWatchApp)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .gradientAppearance, descriptor: photos).support, .manualWatchApp)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .primaryColor, descriptor: photos).support, .listenifyOnly)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .dynamicArtwork, descriptor: photos).support, .listenifyOnly)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .complicationVisibility, descriptor: photos).support, .manualWatchApp)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .typographyPresets, descriptor: photos).support, .listenifyOnly)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .clockPositioning, descriptor: photos).support, .manualWatchApp)
    }

    func testModularAndAnalogClassificationDefaults() {
        let modular = descriptor(family: .modular)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .primaryColor, descriptor: modular).support, .manualWatchApp)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .artworkSelection, descriptor: modular).support, .listenifyOnly)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .complicationPlacement, descriptor: modular).support, .manualWatchApp)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .typographyPresets, descriptor: modular).support, .listenifyOnly)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .clockStyles, descriptor: modular).support, .manualWatchApp)

        let analog = descriptor(family: .analog)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .clockStyles, descriptor: analog).support, .listenifyOnly)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .dynamicArtwork, descriptor: analog).support, .listenifyOnly)
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .secondaryColor, descriptor: analog).support, .manualWatchApp)
    }

    func testDescriptorCapabilityOverridesDefaultsAndSummaryExplainsDesignOnlyOptions() throws {
        let overridden = descriptor(
            family: .modular,
            capabilities: [
                WFKNativeCustomizationCapability(option: .primaryColor, support: .nativeConfiguration, detail: "Fixed Listenify accent color."),
                WFKNativeCustomizationCapability(option: .typographyPresets, support: .templateVariant, detail: "Use the Serif variant template."),
            ],
            complications: [.circular, .inline],
            restrictions: WFKNativeTemplateRestrictions(
                requiresAppStoreDistribution: true,
                requiresPhysicalDeviceValidation: true,
                notes: ["Tested on Apple Watch SE (2nd generation) only."]
            )
        )
        let override = WFKNativeCustomizationCoordinator.classification(for: .primaryColor, descriptor: overridden)
        XCTAssertEqual(override.support, .nativeConfiguration)
        XCTAssertEqual(override.explanation, "Fixed Listenify accent color.")
        XCTAssertEqual(WFKNativeCustomizationCoordinator.classification(for: .typographyPresets, descriptor: overridden).support, .templateVariant)

        let template = try XCTUnwrap(WFKPresetCatalog.template(id: "com.listenify.face.modular"))
        let all = WFKNativeCustomizationCoordinator.classifications(for: overridden, template: template)
        XCTAssertEqual(Set(all.map(\.option)), Set(template.customizationOptions))

        let designOnly = WFKNativeCustomizationCoordinator.designOnlyOptions(for: overridden, template: template)
        XCTAssertFalse(designOnly.isEmpty)
        XCTAssertTrue(designOnly.allSatisfy { $0.support == .listenifyOnly })
        let notice = try XCTUnwrap(WFKNativeCustomizationCoordinator.designOnlyNotice(for: overridden, template: template))
        XCTAssertTrue(notice.contains("Warning") || notice.contains("does not include"))
        for item in designOnly {
            XCTAssertTrue(notice.contains(item.option.title), "Notice should name \(item.option.title)")
        }

        let manual = WFKNativeCustomizationCoordinator.manualWatchAppOptions(for: overridden, template: template)
        XCTAssertTrue(manual.contains { $0.option == .complicationVisibility })

        let lines = WFKNativeCustomizationCoordinator.nativeSummaryLines(for: overridden)
        let joined = lines.joined(separator: "\n")
        XCTAssertTrue(joined.contains("Requires watchOS 9.0 or later"))
        XCTAssertTrue(joined.contains("Face family: Modular"))
        XCTAssertTrue(joined.contains("Circular") || joined.contains("Accessory") || joined.contains("accessoryCircular") || joined.contains("Circular"))
        XCTAssertTrue(joined.contains("TestFlight") || joined.contains("App Store"))
        XCTAssertTrue(joined.contains("Tested on Apple Watch SE (2nd generation) only."))

        let appleOnly = WFKNativeCustomizationCoordinator.nativeSummaryLines(for: descriptor(family: .photos))
        XCTAssertTrue(appleOnly.joined(separator: "\n").contains("Apple's own complications only"))
    }

    func testDiagnosticsSanitizePathsAndNeverIncludeSecrets() throws {
        let fullPath = "/var/mobile/Containers/Data/Application/ABC-123/Documents/OpenTune/WatchFaces/TemplateCache/template.modular-v1.watchface"
        XCTAssertEqual(
            WFKNativeInstallationDiagnosticsSnapshot.sanitizePath(fullPath),
            "…/TemplateCache/template.modular-v1.watchface"
        )
        XCTAssertEqual(WFKNativeInstallationDiagnosticsSnapshot.sanitizePath("/tmp/only"), "…/tmp/only")
        XCTAssertEqual(WFKNativeInstallationDiagnosticsSnapshot.sanitizePath("relative-file.watchface"), "…/relative-file.watchface")
        XCTAssertEqual(WFKNativeInstallationDiagnosticsSnapshot.sanitizePath(""), "…")
        XCTAssertEqual(
            WFKNativeInstallationDiagnosticsSnapshot.sanitizedLocation(fileURL: URL(fileURLWithPath: fullPath), fileName: nil),
            "…/TemplateCache/template.modular-v1.watchface"
        )
        XCTAssertEqual(
            WFKNativeInstallationDiagnosticsSnapshot.sanitizedLocation(fileURL: nil, fileName: "Listenify-Modular.watchface"),
            "…/Listenify-Modular.watchface"
        )
        XCTAssertNil(WFKNativeInstallationDiagnosticsSnapshot.sanitizedLocation(fileURL: nil, fileName: nil))
    }

    func testDiagnosticsBuilderReportsResolutionStateAndSystemError() throws {
        let descriptor = descriptor(family: .modular, complications: [.circular])
        let fileURL = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/SECRET/Documents/OpenTune/WatchFaces/native/Listenify-Modular.watchface")
        let resolution = WFKNativeTemplateResolution(
            presetID: preset,
            status: .ready,
            template: descriptor,
            source: .userImported,
            fileURL: fileURL,
            isInstallable: true,
            summary: "Template ready."
        )
        let snapshot = WFKNativeInstallationDiagnosticsBuilder.snapshot(
            presetID: preset,
            resolution: resolution,
            state: .readyToInstall,
            device: se2,
            featureEnabled: true,
            registryCount: 3,
            downloadProgress: nil,
            complicationRegistrationStatus: "present: com.opentune.ios.watch.widgets",
            now: Date(timeIntervalSince1970: 1_800_000_000)
        )
        XCTAssertEqual(snapshot.selectedPresetID, preset)
        XCTAssertEqual(snapshot.resolvedTemplateID, "template.modular")
        XCTAssertEqual(snapshot.templateSource, "userImported")
        XCTAssertEqual(snapshot.resourceFileName, "Listenify-Modular.watchface")
        XCTAssertEqual(snapshot.resourceURL, "…/native/Listenify-Modular.watchface")
        XCTAssertTrue(snapshot.resourceAvailable)
        XCTAssertEqual(snapshot.integrityStatus, "validated")
        XCTAssertEqual(snapshot.compatibilityStatus, "ready")
        XCTAssertEqual(snapshot.templateVersion, 1)
        XCTAssertEqual(snapshot.releaseStatus, "published")
        XCTAssertEqual(snapshot.downloadStatus, "idle")
        XCTAssertEqual(snapshot.installationState, "readyToInstall")
        XCTAssertEqual(snapshot.templateRegistryCount, 3)
        XCTAssertTrue(snapshot.featureEnabled)
        XCTAssertEqual(snapshot.complicationRegistrationStatus, "present: com.opentune.ios.watch.widgets")
        XCTAssertNil(snapshot.systemErrorDomain)
        XCTAssertNil(snapshot.systemErrorCode)
        XCTAssertTrue(snapshot.notes.contains("watchPaired=true"))
        XCTAssertTrue(snapshot.notes.contains("watchOS=10.2"))
        XCTAssertFalse(snapshot.notes.contains { $0.contains("SECRET") })

        let json = snapshot.sanitizedJSON()
        XCTAssertTrue(json.contains("\"selectedPresetID\""))
        XCTAssertTrue(json.contains("template.modular"))
        XCTAssertFalse(json.contains("SECRET"))
        XCTAssertFalse(json.contains("/var/mobile"))
        XCTAssertFalse(json.lowercased().contains("token"))
        XCTAssertFalse(json.lowercased().contains("authorization"))

        let failure = WFKNativeInstallationFailure(
            kind: .faceNotAvailable,
            detail: "ClockKit error 4",
            systemError: WFKNativeInstallationDiagnosticError(domain: "CLKWatchFaceLibraryErrorDomain", code: 4),
            occurredAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let failedSnapshot = WFKNativeInstallationDiagnosticsBuilder.snapshot(
            presetID: preset,
            resolution: nil,
            state: .failed(failure),
            device: nil,
            featureEnabled: true,
            registryCount: 0,
            complicationRegistrationStatus: "not found in bundle"
        )
        XCTAssertEqual(failedSnapshot.installationState, "failed(faceNotAvailable)")
        XCTAssertEqual(failedSnapshot.systemErrorDomain, "CLKWatchFaceLibraryErrorDomain")
        XCTAssertEqual(failedSnapshot.systemErrorCode, 4)
        XCTAssertTrue(failedSnapshot.notes.contains("watch=none"))
        XCTAssertFalse(failedSnapshot.resourceAvailable)
    }

    func testInstallationStateUserFacingCopyAndFlags() {
        let preparingStates: [WFKNativeInstallationState] = [
            .resolvingTemplate, .checkingCompatibility, .checkingLocalResources,
            .downloadingTemplate(progress: 0.4), .validatingTemplate,
        ]
        for state in preparingStates {
            XCTAssertTrue(state.isPreparing)
            XCTAssertTrue(state.isBusy)
            XCTAssertFalse(state.isReadyToInstall)
            XCTAssertFalse(state.title.isEmpty)
            XCTAssertFalse(state.message.isEmpty)
            XCTAssertFalse(state.systemImage.isEmpty)
            XCTAssertTrue(state.canRetry == false)
        }
        XCTAssertEqual(WFKNativeInstallationState.downloadingTemplate(progress: 0.4).progress, 0.4)
        XCTAssertNil(WFKNativeInstallationState.readyToInstall.progress)
        XCTAssertTrue(WFKNativeInstallationState.readyToInstall.isReadyToInstall)
        XCTAssertTrue(WFKNativeInstallationState.installing.isBusy)
        XCTAssertTrue(WFKNativeInstallationState.installationRequestSucceeded.isSuccess)
        XCTAssertTrue(WFKNativeInstallationState.downloadingTemplate(progress: nil).message.contains("Downloading"))
        let success = WFKNativeInstallationState.installationRequestSucceeded.message
        XCTAssertTrue(success.contains("cannot confirm"))
        XCTAssertTrue(success.contains("active face"))

        let failure = WFKNativeInstallationFailure(kind: .network)
        let failed = WFKNativeInstallationState.failed(failure)
        XCTAssertTrue(failed.isFailure)
        XCTAssertFalse(failed.isUnsupported)
        XCTAssertTrue(failed.canRetry)
        XCTAssertEqual(failed.failure, failure)

        let unsupported = WFKNativeInstallationState.unsupported(WFKNativeInstallationFailure(kind: .noCompatibleTemplate))
        XCTAssertTrue(unsupported.isUnsupported)
        XCTAssertFalse(unsupported.canRetry)
        XCTAssertTrue(unsupported.diagnosticName.hasPrefix("unsupported("))
    }
}
