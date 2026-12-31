import XCTest
import WatchFaceKitCore

final class WFKPresetCatalogTests: XCTestCase {
    func testCatalogHasExactlyTwentyFiveUniquePresets() {
        XCTAssertEqual(WFKPresetCatalog.all.count, 25)
        XCTAssertEqual(Set(WFKPresetCatalog.ids).count, 25)
        XCTAssertEqual(Set(WFKPresetCatalog.all.map(\.displayName)).count, 25)
    }

    func testExpectedPresetIdentifiersExist() {
        let expectedSlugs = [
            "artwork", "modular", "analog", "minimal", "rewind",
            "dj", "workout", "offline", "vinyl", "neon",
            "gradient", "midnight", "mono", "spectrum", "artist",
            "album", "playlist", "favorites", "radio", "discovery",
            "studio", "classic", "ambient", "focus", "signature",
        ]
        for slug in expectedSlugs {
            let id = "com.listenify.face.\(slug)"
            XCTAssertNotNil(WFKPresetCatalog.template(id: id), "Missing preset \(id)")
        }
        XCTAssertNil(WFKPresetCatalog.template(id: "com.listenify.face.does-not-exist"))
    }

    func testEveryPresetDeclaresSupportedOptionsAndSlots() {
        for template in WFKPresetCatalog.all {
            XCTAssertTrue(template.id.hasPrefix("com.listenify.face."), template.id)
            XCTAssertFalse(template.displayName.isEmpty, template.id)
            XCTAssertFalse(template.summary.isEmpty, template.id)
            XCTAssertFalse(template.keywords.isEmpty, template.id)
            XCTAssertFalse(template.customizationOptions.isEmpty, template.id)
            XCTAssertFalse(template.complicationSlots.isEmpty, template.id)
            XCTAssertEqual(Set(template.complicationSlots).count, template.complicationSlots.count, template.id)
            XCTAssertTrue(template.sortedComplicationSlots.map(\.displayOrder) == template.sortedComplicationSlots.map(\.displayOrder).sorted(), template.id)
            XCTAssertEqual(template.minimumWatchOSVersion, "9.0", template.id)
            // No preset claims native installation without a validated package.
            XCTAssertFalse(template.nativeCapability.isValidated, template.id)
            XCTAssertNotNil(template.nativeCapability.unavailableReason, template.id)
            XCTAssertEqual(template.renderingMode, .inAppSimulated, template.id)
            for option in template.customizationOptions {
                XCTAssertTrue(template.supports(option: option), template.id)
            }
            for source in template.artworkCapabilities.supportedSourceKinds {
                XCTAssertTrue(template.supports(sourceKind: source), template.id)
            }
            for slot in template.complicationSlots {
                XCTAssertTrue(template.supports(slot: slot), template.id)
            }
            XCTAssertEqual(template.preview.style.palette.isAutomatic, false, template.id)
            XCTAssertGreaterThanOrEqual(template.preview.style.palette.textContrastRatio, WFKValidationEngine.minimumTextContrast - 0.01, template.id)
            XCTAssertGreaterThanOrEqual(template.preview.style.palette.primaryContrastRatio, WFKValidationEngine.minimumAccentContrast - 0.01, template.id)
        }
    }

    func testEveryCategoryHasAtLeastOnePreset() {
        for category in WFKFaceCategory.allCases {
            let matches = WFKPresetCatalog.all.filter { $0.category == category }
            XCTAssertFalse(matches.isEmpty, "No preset for \(category.rawValue)")
        }
    }

    func testTemplateEngineFeaturedAndCollectionsStayInSync() {
        let engine = WFKTemplateEngine()
        XCTAssertEqual(engine.templates.count, 25)
        XCTAssertFalse(engine.featured.isEmpty)
        for template in engine.featured {
            XCTAssertNotNil(engine.template(id: template.id))
        }
        XCTAssertFalse(engine.collections.isEmpty)
        let all = engine.collections.first { $0.id == "collection.all" }
        XCTAssertNotNil(all)
        XCTAssertEqual(Set(all?.templateIDs ?? []), Set(engine.templates.map(\.id)))
        // No native collection exists until a validated template is registered.
        XCTAssertNil(engine.collections.first { $0.id == "collection.native" })
    }

    func testColorPaletteHexParsingAndContrast() throws {
        let red = try XCTUnwrap(WFKColorComponents(hex: "#FF0000"))
        XCTAssertEqual(red.red, 1, accuracy: 0.001)
        XCTAssertEqual(red.green, 0, accuracy: 0.001)
        XCTAssertEqual(red.blue, 0, accuracy: 0.001)
        XCTAssertEqual(red.hexString, "#FF0000")
        XCTAssertNil(WFKColorComponents(hex: "not-a-color"))

        let palette = WFKColorPalette.seeded("listenify-night-drive")
        XCTAssertGreaterThanOrEqual(palette.textContrastRatio, 4.5 - 0.01)
        XCTAssertGreaterThanOrEqual(palette.primaryContrastRatio, 3.0 - 0.01)
        // Seeded generation is deterministic.
        XCTAssertEqual(palette, WFKColorPalette.seeded("listenify-night-drive"))
    }
}
