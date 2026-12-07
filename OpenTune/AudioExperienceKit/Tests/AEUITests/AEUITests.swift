import Foundation
import XCTest
import SwiftUI
@testable import AEUI
import AudioExperienceKit

final class AESupportedLabelGateTests: XCTestCase {
    func testOnlyVerifiedStatesRender() {
        XCTAssertTrue(AESupportedLabelGate.isVisible(.optimized))
        XCTAssertTrue(AESupportedLabelGate.isVisible(.partiallySupported(reason: "48 kHz only")))

        XCTAssertFalse(AESupportedLabelGate.isVisible(.notAnalyzed))
        XCTAssertFalse(AESupportedLabelGate.isVisible(.queued))
        XCTAssertFalse(AESupportedLabelGate.isVisible(.analyzing))
        XCTAssertFalse(AESupportedLabelGate.isVisible(.optimizing))
        XCTAssertFalse(AESupportedLabelGate.isVisible(.outdated))
        XCTAssertFalse(AESupportedLabelGate.isVisible(.unsupported(reason: "DRM")))
        XCTAssertFalse(AESupportedLabelGate.isVisible(.failed(reason: "CRC")))
    }

    func testExactBadgeText() {
        XCTAssertEqual(AESupportedLabelGate.text, "OpenTunes Optimized")
        XCTAssertFalse(AESupportedLabelGate.accessibilityDescription(.optimized).contains("OAX"))
    }
}

final class ArtworkContrastResolverTests: XCTestCase {
    func testBlackOnWhiteAndWhiteOnBlack() {
        XCTAssertEqual(ArtworkContrastResolver.foreground(for: .white), .black)
        XCTAssertEqual(ArtworkContrastResolver.foreground(for: .black), .white)
    }

    func testContrastRatioExtremes() {
        XCTAssertEqual(ArtworkContrastResolver.contrastRatio(.black, .white), 21, accuracy: 0.01)
        XCTAssertEqual(ArtworkContrastResolver.contrastRatio(.black, .black), 1, accuracy: 0.0001)
    }

    func testMidGreyMeetsAAAWithChosenForeground() {
        let midGrey = AEColorComponents(red: 0.5, green: 0.5, blue: 0.5)
        let foreground = ArtworkContrastResolver.foreground(for: midGrey)
        XCTAssertTrue(ArtworkContrastResolver.meetsWCAG(foreground: foreground, background: midGrey))
    }

    func testLuminanceOrdering() {
        XCTAssertGreaterThan(AEColorComponents.white.relativeLuminance, AEColorComponents.black.relativeLuminance)
        let red = AEColorComponents(red: 1, green: 0, blue: 0)
        XCTAssertLessThan(red.relativeLuminance, AEColorComponents.white.relativeLuminance)
    }
}

@MainActor
final class SettingsModelTests: XCTestCase {
    func testRoundTripThroughStore() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("aeui-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("configuration.json")

        let store = AEConfigurationStore(url: url)
        let model = AudioExperienceSettingsModel(configuration: .default, store: store)
        model.configuration.quality.targetLUFS = -16
        model.configuration.immersive.hoaOrder = 3
        model.configuration.quality.preferOriginalAudio = true
        await model.save()

        let loaded = AudioExperienceSettingsModel(configuration: .default, store: AEConfigurationStore(url: url))
        await loaded.load()
        XCTAssertEqual(loaded.configuration.quality.targetLUFS, -16, accuracy: 0.001)
        XCTAssertEqual(loaded.configuration.immersive.hoaOrder, 3)
        XCTAssertTrue(loaded.configuration.quality.preferOriginalAudio)
    }

    func testSanitizerClampsUnsafeValues() {
        var configuration = AEConfiguration.default
        configuration.quality.targetLUFS = 5
        configuration.immersive.hoaOrder = 9
        configuration.immersive.spatialIntensity = 4
        configuration.optimization.maximumConcurrentJobs = 100
        configuration.adaptive.eqBands = [
            AEEQBand(type: .peaking, frequency: 100_000, gainDB: 90, q: 0),
        ]
        let sanitized = AudioExperienceSettingsModel.sanitized(configuration)
        XCTAssertEqual(sanitized.quality.targetLUFS, -5)
        XCTAssertEqual(sanitized.immersive.hoaOrder, 3)
        XCTAssertEqual(sanitized.immersive.spatialIntensity, 1)
        XCTAssertEqual(sanitized.optimization.maximumConcurrentJobs, 8)
        XCTAssertEqual(sanitized.adaptive.eqBands.first?.frequency, 20_000)
        XCTAssertEqual(sanitized.adaptive.eqBands.first?.gainDB, 36)
        XCTAssertEqual(sanitized.adaptive.eqBands.first?.q, 0.1)
    }

    func testDerivedStateUsesRealValues() {
        let model = AudioExperienceSettingsModel(configuration: .default)
        XCTAssertFalse(model.isOriginalAudio)
        model.configuration.quality.preferOriginalAudio = true
        XCTAssertTrue(model.isOriginalAudio)
        XCTAssertEqual(model.routeDescription, "No output route detected")
        XCTAssertTrue(model.versionSummary.contains("Audio Experience"))
    }
}

final class EQCurveMathTests: XCTestCase {
    func testPeakingGainAtCentreFrequency() {
        let band = AEEQBand(type: .peaking, frequency: 1_000, gainDB: 6, q: 1)
        let magnitude = AEEQCurveMath.magnitudeDB(band: band, at: 1_000, sampleRate: 48_000)
        XCTAssertEqual(magnitude, 6, accuracy: 0.05)
    }

    func testFlatBandIsZeroEverywhere() {
        let band = AEEQBand(type: .peaking, frequency: 1_000, gainDB: 0, q: 1)
        for frequency in [100.0, 500, 1_000, 4_000, 12_000] {
            XCTAssertEqual(
                AEEQCurveMath.magnitudeDB(band: band, at: frequency, sampleRate: 48_000),
                0,
                accuracy: 0.0001
            )
        }
    }

    func testResponseCombinesBands() {
        let bands = [
            AEEQBand(type: .lowShelf, frequency: 100, gainDB: 3, q: 0.707),
            AEEQBand(type: .highShelf, frequency: 8_000, gainDB: 2, q: 0.707),
        ]
        let response = AEEQCurveMath.responseDB(
            bands: bands,
            frequencies: [50, 1_000, 16_000],
            sampleRate: 48_000
        )
        XCTAssertEqual(response.count, 3)
        XCTAssertGreaterThan(response[0], 1)
        XCTAssertGreaterThan(response[2], 1)
    }

    func testLogFrequencyGrid() {
        let frequencies = AEEQCurveMath.logFrequencies(count: 5)
        XCTAssertEqual(frequencies.first ?? 0, 20, accuracy: 0.001)
        XCTAssertEqual(frequencies.last ?? 0, 20_000, accuracy: 0.5)
    }
}

final class SpatialProjectionTests: XCTestCase {
    func testFrontCentre() {
        let point = SpatialStageProjection.project(azimuthDegrees: 0, elevationDegrees: 0)
        XCTAssertEqual(point.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(point.y, 0.5, accuracy: 0.0001)
    }

    func testRightIsRightOfCentre() {
        let right = SpatialStageProjection.project(azimuthDegrees: 90, elevationDegrees: 0)
        XCTAssertGreaterThan(right.x, 0.5)
        XCTAssertEqual(right.y, 0.5, accuracy: 0.0001)
    }

    func testElevationMovesUpTheCanvas() {
        let above = SpatialStageProjection.project(azimuthDegrees: 0, elevationDegrees: 90)
        XCTAssertEqual(above.y, 0, accuracy: 0.0001)
    }
}

final class MarketingPresentationTests: XCTestCase {
    func testAllPresentationsAreReachable() {
        XCTAssertEqual(OAXImmersiveMarketingUI.Presentation.allCases.count, 3)
        XCTAssertTrue(OAXImmersiveMarketingUI.Presentation.allCases.contains(.compactCard))
        XCTAssertTrue(OAXImmersiveMarketingUI.Presentation.allCases.contains(.expandedSheet))
        XCTAssertTrue(OAXImmersiveMarketingUI.Presentation.allCases.contains(.onboardingFlow))
    }

    func testFeatureCopyNeverLeaksInternalCodename() {
        for feature in AudioExperienceFeature.all {
            XCTAssertFalse(feature.title.contains("OAX"))
            XCTAssertFalse(feature.detail.contains("AEBF"))
            XCTAssertFalse(feature.detail.contains("AELC"))
        }
    }
}

#if os(macOS)
import AppKit

/// Real offscreen renders of the shipped SwiftUI views. These catch a blank or crashed view tree that
/// logic tests cannot: the bitmap is produced by `ImageRenderer` from the actual view bodies.
@MainActor
final class AEUIRenderTests: XCTestCase {
    private func render(_ view: some View, width: CGFloat, height: CGFloat) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height))
        renderer.scale = 1
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            throw XCTSkip("ImageRenderer produced no bitmap on this host")
        }
        return rep
    }

    private func distinctColourCount(_ rep: NSBitmapImageRep) -> Int {
        var colours = Set<UInt32>()
        let step = max(1, rep.pixelsWide / 200)
        for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
            for x in stride(from: 0, to: rep.pixelsWide, by: step) {
                guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let key = UInt32(colour.redComponent * 255) << 16
                    | UInt32(colour.greenComponent * 255) << 8
                    | UInt32(colour.blueComponent * 255)
                colours.insert(key)
            }
        }
        return colours.count
    }

    func testSettingsScreenRendersNonUniformBitmap() throws {
        // `Form` lays out through AppKit on macOS, so the screen is hosted in an NSHostingView and
        // drawn through its cache display. That is still the real view tree, not a mock.
        let model = AudioExperienceSettingsModel(isSDKAvailable: true)
        let host = NSHostingView(rootView: AudioExperienceSettingsView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 1_400)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw XCTSkip("No bitmap representation available")
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        XCTAssertGreaterThan(rep.pixelsWide, 0)
        XCTAssertGreaterThan(rep.pixelsHigh, 0)
        XCTAssertGreaterThan(distinctColourCount(rep), 6, "A rendered Form must contain text, separators and controls")
    }

    func testOptimizedBadgeRenders() throws {
        let rep = try render(AESupportedLabelUI(state: .optimized, style: .compact), width: 220, height: 40)
        XCTAssertGreaterThan(rep.pixelsWide, 0)
        XCTAssertGreaterThan(distinctColourCount(rep), 2, "The badge must draw its symbol and text")
    }
}
#endif
