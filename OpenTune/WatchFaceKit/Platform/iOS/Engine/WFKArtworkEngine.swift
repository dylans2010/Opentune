import Foundation
import WatchFaceKitCore
import UIKit
import CoreImage
import ImageIO

/// A resolved artwork choice before processing. `reference` is what gets saved
/// with the design; `remoteURL` / `imageData` are the bytes source only.
public struct WFKArtworkCandidate: Sendable {
    public var source: WFKArtworkSource
    public var reference: WFKArtworkReference?
    public var remoteURL: URL?
    public var imageData: Data?
    public var palette: WFKColorPalette?
    public var displayTitle: String

    public init(
        source: WFKArtworkSource,
        reference: WFKArtworkReference? = nil,
        remoteURL: URL? = nil,
        imageData: Data? = nil,
        palette: WFKColorPalette? = nil,
        displayTitle: String
    ) {
        self.source = source
        self.reference = reference
        self.remoteURL = remoteURL
        self.imageData = imageData
        self.palette = palette
        self.displayTitle = displayTitle
    }
}

/// Watch-size artwork prepared off the main actor. `data` is a square JPEG at
/// `pixelWidth`×`pixelHeight` with crop, brightness, contrast and blur applied.
public struct WFKPreparedArtwork: Sendable, Equatable {
    public var data: Data
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var extracted: WFKExtractedColors

    public init(data: Data, pixelWidth: Int, pixelHeight: Int, extracted: WFKExtractedColors) {
        self.data = data
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.extracted = extracted
    }
}

/// Fetches and processes artwork for faces.
///
/// - Remote artwork goes through the existing `ArtworkCache` (deduplicated,
///   memory- and disk-bounded), never a second downloader.
/// - Rendering (crop, scale, colour controls, blur, JPEG encode) runs in a
///   detached utility task using both existing Core Image infrastructure and
///   `ArtworkCache.sharedCIContext`.
/// - Results are small (480 px square) so a full gallery never loads
///   high-resolution artwork into memory at once.
public actor WFKArtworkEngine {
    public static let shared = WFKArtworkEngine()

    private var inFlight: [String: Task<WFKPreparedArtwork?, Never>] = [:]

    public init() {}

    public func prepare(
        remoteURL: URL,
        cacheKey: String,
        configuration: WFKArtworkConfiguration,
        pixelSize: Int = WFKConstants.artworkRetinaPixelSize
    ) async -> WFKPreparedArtwork? {
        guard remoteURL.scheme?.lowercased() == "https" || remoteURL.scheme?.lowercased() == "http" else { return nil }
        let key = Self.jobKey(prefix: "remote", cacheKey: cacheKey, configuration: configuration, pixelSize: pixelSize)
        if let existing = inFlight[key] { return await existing.value }
        let task = Task<WFKPreparedArtwork?, Never> { [configuration] in
            guard !Task.isCancelled else { return nil }
            guard let image = await ArtworkCache.shared.image(for: remoteURL, maxPixelSize: 640, priority: .visibleContent),
                  let sourceData = image.jpegData(compressionQuality: 0.94) else {
                return nil
            }
            guard !Task.isCancelled else { return nil }
            let result = await Task.detached(priority: .userInitiated) {
                WFKArtworkEngine.render(data: sourceData, configuration: configuration, pixelSize: pixelSize)
            }.value
            return result
        }
        inFlight[key] = task
        let result = await task.value
        inFlight.removeValue(forKey: key)
        return result
    }

    public func prepare(
        data: Data,
        cacheKey: String,
        configuration: WFKArtworkConfiguration,
        pixelSize: Int = WFKConstants.artworkRetinaPixelSize
    ) async -> WFKPreparedArtwork? {
        let key = Self.jobKey(prefix: "data", cacheKey: cacheKey, configuration: configuration, pixelSize: pixelSize)
        if let existing = inFlight[key] { return await existing.value }
        let task = Task<WFKPreparedArtwork?, Never> { [configuration] in
            guard !Task.isCancelled else { return nil }
            return await Task.detached(priority: .userInitiated) {
                WFKArtworkEngine.render(data: data, configuration: configuration, pixelSize: pixelSize)
            }.value
        }
        inFlight[key] = task
        let result = await task.value
        inFlight.removeValue(forKey: key)
        return result
    }

    /// Cancels queued work (for example when the editor closes).
    public func cancelAll() {
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
    }

    private nonisolated static func jobKey(prefix: String, cacheKey: String, configuration: WFKArtworkConfiguration, pixelSize: Int) -> String {
        let crop = configuration.crop.clamped()
        return [
            prefix, cacheKey,
            String(format: "%.3f,%.3f,%.3f,%.3f", crop.x, crop.y, crop.width, crop.height),
            String(format: "%.3f,%.3f,%.3f", configuration.brightness, configuration.contrast, configuration.blur),
            "\(pixelSize)",
        ].joined(separator: "|")
    }

    /// Pure rendering step. Safe to call from any background executor.
    public nonisolated static func render(
        data: Data,
        configuration: WFKArtworkConfiguration,
        pixelSize: Int = WFKConstants.artworkRetinaPixelSize
    ) -> WFKPreparedArtwork? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
            return nil
        }
        let side = CGFloat(max(64, min(pixelSize, 1024)))
        let input = CIImage(cgImage: cgImage)
        let extent = input.extent
        guard extent.width > 0, extent.height > 0 else { return nil }

        // 1. Normalised crop (origin top-left) converted to Core Image space.
        let crop = configuration.crop.clamped()
        let cropRect = CGRect(
            x: extent.minX + extent.width * crop.x,
            y: extent.minY + extent.height * (1 - crop.y - crop.height),
            width: max(1, extent.width * crop.width),
            height: max(1, extent.height * crop.height)
        )
        var image = input.cropped(to: cropRect)
            .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))

        // 2. Aspect-fill into a square of `side` points.
        let scaledWidth = image.extent.width
        let scaledHeight = image.extent.height
        let scale = max(side / scaledWidth, side / scaledHeight)
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let overflowX = max(0, (image.extent.width - side) / 2)
        let overflowY = max(0, (image.extent.height - side) / 2)
        let square = CGRect(x: overflowX, y: overflowY, width: side, height: side)
        image = image.cropped(to: square).transformed(by: CGAffineTransform(translationX: -overflowX, y: -overflowY))

        // 3. Brightness and contrast.
        if abs(configuration.brightness) > 0.001 || abs(configuration.contrast - 1) > 0.001 {
            if let filter = CIFilter(name: "CIColorControls", parameters: [
                kCIInputImageKey: image,
                kCIInputBrightnessKey: configuration.brightness,
                kCIInputContrastKey: configuration.contrast,
                kCIInputSaturationKey: 1.0,
            ]), let output = filter.outputImage {
                image = output
            }
        }

        // 4. Gaussian blur, clamped so the edges do not fade to transparent.
        if configuration.blur > 0.001 {
            let radius = configuration.blur * 18
            if let filter = CIFilter(name: "CIGaussianBlur", parameters: [
                kCIInputImageKey: image.clampedToExtent(),
                kCIInputRadiusKey: radius,
            ]), let output = filter.outputImage {
                image = output.cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
            }
        }

        let target = CGRect(x: 0, y: 0, width: side, height: side)
        guard let cgOut = ArtworkCache.sharedCIContext.createCGImage(image, from: target) else { return nil }
        guard let jpeg = UIImage(cgImage: cgOut).jpegData(compressionQuality: 0.82) else { return nil }
        let extracted = WFKColorExtractionEngine.extractColors(from: jpeg)
        return WFKPreparedArtwork(data: jpeg, pixelWidth: Int(side), pixelHeight: Int(side), extracted: extracted)
    }

    public nonisolated static func palette(from data: Data, preferDarkBackground: Bool = true) -> WFKColorPalette? {
        WFKColorExtractionEngine.palette(from: data, preferDarkBackground: preferDarkBackground)
    }
}
