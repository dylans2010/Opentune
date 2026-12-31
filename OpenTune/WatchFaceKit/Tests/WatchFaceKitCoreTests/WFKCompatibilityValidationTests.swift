import XCTest
import WatchFaceKitCore

final class WFKCompatibilityValidationTests: XCTestCase {
    private func template(_ slug: String) throws -> WFKFaceTemplate {
        try XCTUnwrap(WFKPresetCatalog.template(id: "com.listenify.face.\(slug)"))
    }

    private func watchModel(_ identifier: String, _ version: String) -> WFKDeviceProfile {
        WFKDeviceProfile(name: "Test Watch", modelIdentifier: identifier, watchOSVersion: version, isPaired: true)
    }

    func testNoWatchAllowsDesignButNotNativeInstall() throws {
        let result = WFKCompatibilityEngine.evaluate(template: try template("modular"), device: nil)
        XCTAssertTrue(result.isCompatible)
        XCTAssertFalse(result.nativeInstallationSupported)
    }

    func testWatchOSBelowNineIsIncompatible() throws {
        let device = watchModel("Watch5,9", "8.7")
        let result = WFKCompatibilityEngine.evaluate(template: try template("modular"), device: device)
        XCTAssertFalse(result.isCompatible)
        XCTAssertTrue(result.issues.contains { $0.kind == .watchOSVersion })
        XCTAssertFalse(result.nativeInstallationSupported)
        let native = WFKCompatibilityEngine.evaluateNativeInstallation(template: try template("modular"), device: device)
        XCTAssertFalse(native.nativeInstallationSupported)
    }

    func testAppleWatchSEWithoutAlwaysOnDisplayIsCompatibleForInAppUse() throws {
        let device = watchModel("Watch5,9", "10.2")
        XCTAssertEqual(device.model, .se1)
        XCTAssertFalse(device.model.supportsAlwaysOnDisplay)
        XCTAssertTrue(device.hasKnownIdentity)
        XCTAssertTrue(device.supportsNativeFaceInstallation)

        let result = WFKCompatibilityEngine.evaluate(template: try template("modular"), device: device)
        XCTAssertTrue(result.isCompatible)
        // No validated .watchface package is registered, so native install is
        // never offered for a preset on its own.
        XCTAssertFalse(result.nativeInstallationSupported)
        let metadata = WFKCompatibilityEngine.compatibilityMetadata(template: try template("modular"), device: device)
        XCTAssertEqual(metadata.renderingMode, .inAppSimulated)
        XCTAssertNil(metadata.nativeTemplateIdentifier)
    }

    func testValidatedNativeTemplateEnablesNativeInstallationOnlyWhenValid() throws {
        let descriptor = WFKNativeTemplateDescriptor(
            id: "native.modular",
            presetID: "com.listenify.face.modular",
            displayName: "Listenify Modular",
            fileName: "listenify-modular.watchface",
            fileSizeBytes: 4096,
            origin: .userImported
        )
        let engine = WFKTemplateEngine(nativeTemplates: [descriptor])
        let validated = try XCTUnwrap(engine.template(id: "com.listenify.face.modular"))
        XCTAssertTrue(validated.nativeCapability.isValidated)
        XCTAssertEqual(validated.nativeCapability.identifier, "native.modular")
        XCTAssertEqual(engine.nativeDescriptor(for: validated)?.id, "native.modular")
        XCTAssertFalse(engine.collections.first { $0.id == "collection.native" }?.templateIDs.isEmpty ?? true)

        let se = watchModel("Watch5,9", "10.2")
        let native = WFKCompatibilityEngine.evaluateNativeInstallation(template: validated, device: se)
        XCTAssertTrue(native.nativeInstallationSupported)
        XCTAssertTrue(native.isCompatible)
        let metadata = WFKCompatibilityEngine.compatibilityMetadata(template: validated, device: se)
        XCTAssertEqual(metadata.renderingMode, .nativeSystemFace)
        XCTAssertEqual(metadata.nativeTemplateIdentifier, "native.modular")

        // Unsafe or malformed descriptors are ignored, so the preset falls back
        // to an in-app design instead of offering installation.
        let unsafe = WFKNativeTemplateDescriptor(
            id: "native.evil",
            presetID: "com.listenify.face.modular",
            displayName: "Evil",
            fileName: "../evil.watchface",
            fileSizeBytes: 10,
            origin: .userImported
        )
        let unsafeEngine = WFKTemplateEngine(nativeTemplates: [unsafe])
        let fallback = try XCTUnwrap(unsafeEngine.template(id: "com.listenify.face.modular"))
        XCTAssertFalse(fallback.nativeCapability.isValidated)
        XCTAssertTrue(unsafeEngine.nativeTemplates.isEmpty)
    }

    func testComplicationFamilyCompatibility() {
        XCTAssertTrue(WFKValidationEngine.isCompatible(.nowPlaying, with: .inline))
        XCTAssertTrue(WFKValidationEngine.isCompatible(.currentSong, with: .bottom))
        XCTAssertTrue(WFKValidationEngine.isCompatible(.albumArtwork, with: .topLeft))
        XCTAssertFalse(WFKValidationEngine.isCompatible(.currentSong, with: .inline))
        XCTAssertFalse(WFKValidationEngine.isCompatible(.albumArtwork, with: .inline))
        XCTAssertFalse(WFKValidationEngine.isCompatible(.listeningTime, with: .corner))
        XCTAssertFalse(WFKValidationEngine.isCompatible(.dailyListeningActivity, with: .topLeft))
        for kind in WFKComplicationKind.allCases {
            XCTAssertFalse(kind.supportedFamilies.isEmpty, kind.rawValue)
            XCTAssertFalse(kind.isInteractive, kind.rawValue)
        }
    }

    func testIncompatibleComplicationIsRejectedByValidation() throws {
        let focus = try template("focus")
        // focus only has an inline slot; currentSong does not fit inline.
        var design = WFKWatchFace(
            name: "Focus Test",
            templateID: focus.id,
            style: focus.preview.style,
            complications: [WFKComplicationAssignment(slot: .inline, kind: .currentSong)]
        )
        let report = WFKValidationEngine.validate(design, templates: WFKPresetCatalog.all)
        XCTAssertFalse(report.isValid)
        XCTAssertTrue(report.issues.contains { $0.field == "complications.inline" })

        design.complications = [WFKComplicationAssignment(slot: .inline, kind: .nowPlaying)]
        XCTAssertTrue(WFKValidationEngine.validate(design, templates: WFKPresetCatalog.all).isValid)

        // A position the template does not have is rejected too.
        design.complications = [WFKComplicationAssignment(slot: .topLeft, kind: .favorites)]
        let slotReport = WFKValidationEngine.validate(design, templates: WFKPresetCatalog.all)
        XCTAssertTrue(slotReport.issues.contains { $0.field == "complications.topLeft" })
    }

    func testUnknownTemplateIsRejected() {
        var design = WFKWatchFace(name: "Mystery", templateID: "com.listenify.face.unknown", style: .init())
        design.complications = []
        let report = WFKValidationEngine.validate(design, templates: WFKPresetCatalog.all)
        XCTAssertFalse(report.isValid)
        XCTAssertTrue(report.issues.contains { $0.field == "templateID" })
    }

    func testNameValidationSanitizationAndUniqueness() throws {
        XCTAssertFalse(WFKValidationEngine.validateName("").isValid)
        XCTAssertFalse(WFKValidationEngine.validateName("   ").isValid)
        XCTAssertFalse(WFKValidationEngine.validateName(String(repeating: "a", count: WFKConstants.maxDesignNameLength + 1)).isValid)
        XCTAssertTrue(WFKValidationEngine.validateName("Night Drive").isValid)

        let long = String(repeating: "a", count: 80)
        let sanitized = WFKValidationEngine.sanitizedName(long)
        XCTAssertLessThanOrEqual(sanitized.count, WFKConstants.maxDesignNameLength)
        XCTAssertFalse(sanitized.isEmpty)

        let existing = ["Night Drive", "Night Drive 2"]
        let unique = WFKValidationEngine.uniqueName("Night Drive", existing: existing)
        XCTAssertFalse(existing.contains(unique))
        XCTAssertLessThanOrEqual(unique.count, WFKConstants.maxDesignNameLength)
        XCTAssertTrue(unique.hasPrefix("Night Drive"))
    }

    func testDesignStructureValidation() throws {
        let focus = try template("focus")
        var design = WFKWatchFace(name: "Focus", templateID: focus.id, style: focus.preview.style)
        XCTAssertNoThrow(try WFKValidationEngine.validateStructure(design))

        design.style = WFKFaceStyle()
        XCTAssertNoThrow(try WFKValidationEngine.validateStructure(design))
        // The default style has no artwork, which the palette-only focus
        // template allows, so the full validation passes too.
        let full = WFKValidationEngine.validate(design, templates: WFKPresetCatalog.all)
        XCTAssertTrue(full.isValid, "\(full.issues.map(\.field))")

        var badPalette = WFKColorPalette.seeded("x")
        badPalette.background = WFKColorComponents(red: 0.5, green: 0.5, blue: 0.5)
        badPalette.text = WFKColorComponents(red: 0.52, green: 0.52, blue: 0.52)
        let paletteReport = WFKValidationEngine.validate(palette: badPalette)
        XCTAssertFalse(paletteReport.isValid)
    }
}
