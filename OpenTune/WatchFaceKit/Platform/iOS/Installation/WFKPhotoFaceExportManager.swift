import Foundation
import WatchFaceKitCore
import UIKit

/// Prepares a watch-resolution image for Apple's Photos watch face workflow.
///
/// Apple's documented APIs do not let an app create or install a Photos watch
/// face from an arbitrary image. Listenify therefore exports a finished JPEG
/// that the user adds to the Photos watch face through Apple's Watch app. The
/// exported image is never presented as a `.watchface` package.
///
/// Artwork handling reuses `WFKArtworkEngine` (crop, brightness, contrast,
/// blur) and adds the palette gradient / overlay treatment, then renders at
/// watch resolution. The file is written to the existing Exports folder and
/// shared with the system share sheet; no photo library permission is needed.
@MainActor
public final class WFKPhotoFaceExportManager {
    public static let shared = WFKPhotoFaceExportManager()

    /// Square rendering size close to Apple Watch Retina face dimensions.
    public static let pixelSize = 480

    private init() {}

    /// Renders artwork for the design into a JPEG file. Throws
    /// `WFKError.missingArtwork` when the design has no usable artwork.
    public func exportPhoto(for design: WFKWatchFace) async throws -> URL {
        let manager = WFKManager.shared
        guard let sourceData = await sourceArtworkData(for: design) else {
            throw WFKError.missingArtwork("This design has no artwork to export. Choose album, artist, playlist or custom artwork first.")
        }
        guard let prepared = await WFKArtworkEngine.shared.prepare(
            data: sourceData,
            cacheKey: "photo-export-\(design.id)",
            configuration: design.style.artwork,
            pixelSize: WFKPhotoFaceExportManager.pixelSize
        ) else {
            throw WFKError.persistenceFailed("The artwork could not be prepared for the Photos face.")
        }
        let styled = WFKPhotoFaceExportManager.applyingPaletteOverlay(data: prepared.data, style: design.style) ?? prepared.data
        let base = WFKValidationEngine.sanitizedName(design.name).replacingOccurrences(of: " ", with: "-")
        let fileName = "\(base)-photos-face.jpg"
        do {
            return try await manager.storage.writeExportFile(styled, fileName: fileName)
        } catch let error as WFKError {
            throw error
        } catch {
            throw WFKError.persistenceFailed("The photo could not be saved for sharing.")
        }
    }

    /// Loads artwork bytes from the local artwork store, or from the existing
    /// artwork cache when the reference points at an already-used remote image.
    /// Nothing new is downloaded from an arbitrary source.
    private func sourceArtworkData(for design: WFKWatchFace) async -> Data? {
        let manager = WFKManager.shared
        if let fileName = design.style.artwork.reference?.localFileName,
           let data = await manager.storage.artworkData(fileName: fileName),
           !data.isEmpty {
            return data
        }
        if let raw = design.style.artwork.reference?.remoteURLString,
           let url = URL(string: raw),
           let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http",
           let image = await ArtworkCache.shared.image(for: url, maxPixelSize: 1024, priority: .visibleContent),
           let data = image.jpegData(compressionQuality: 0.94) {
            return data
        }
        return nil
    }

    /// Paints the configured gradient and overlay treatment over the prepared
    /// square artwork using the design palette.
    private static func applyingPaletteOverlay(data: Data, style: WFKFaceStyle) -> Data? {
        let configuration = style.artwork
        guard configuration.gradient != .none || configuration.overlay != .none else { return nil }
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let palette = style.palette
        let renderer = UIGraphicsImageRenderer(size: size)
        let rendered = renderer.image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            let cg = context.cgContext
            if configuration.gradient != .none {
                let accent = UIColor(palette.accent.color)
                let colors = [
                    accent.withAlphaComponent(0).cgColor,
                    accent.withAlphaComponent(0.45).cgColor,
                ] as CFArray
                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: colors,
                    locations: [0, 1]
                ) {
                    cg.drawLinearGradient(
                        gradient,
                        start: .zero,
                        end: CGPoint(x: 0, y: size.height),
                        options: []
                    )
                }
            }
            if configuration.overlay != .none {
                let background = UIColor(palette.background.color)
                cg.setFillColor(background.withAlphaComponent(0.30).cgColor)
                cg.fill(CGRect(origin: .zero, size: size))
            }
        }
        return rendered.jpegData(compressionQuality: 0.9)
    }
}
