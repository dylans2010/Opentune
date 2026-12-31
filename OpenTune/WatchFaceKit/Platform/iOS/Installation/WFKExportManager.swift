import Foundation
import WatchFaceKitCore
import UIKit

/// Writes shareable `.listenifyface` design packages and prepares validated
/// native `.watchface` packages for the system share sheet.
///
/// The two formats are deliberately separate: `.listenifyface` is Listenify's
/// editable design format; `.watchface` is only ever a validated package that
/// originated from Apple's Watch app or a developer's legitimate template.
@MainActor
public final class WFKExportManager {
    public static let shared = WFKExportManager()

    private init() {}

    /// Exports a saved design as a versioned `.listenifyface` file.
    /// Third-party artwork is never embedded; only user-provided artwork the
    /// user explicitly chose to include is embedded (when it fits the limit).
    public func exportDesign(_ design: WFKWatchFace, embedUserArtwork: Bool = true) async throws -> URL {
        let manager = WFKManager.shared
        var shared = design.sanitizedCopyForSharing()
        shared.isFavorite = false
        shared.syncState = .localOnly
        if let reference = shared.style.artwork.reference {
            shared.style.artwork.reference = reference.strippedForSharing()
        }

        var embedded: WFKEmbeddedArtwork?
        if embedUserArtwork,
           design.style.artwork.reference?.rights == .userProvided,
           let fileName = design.style.artwork.reference?.localFileName,
           let data = await manager.storage.artworkData(fileName: fileName),
           data.count <= WFKConstants.maxEmbeddedArtworkBytes,
           let image = UIImage(data: data) {
            let pixels = image.size
            embedded = WFKEmbeddedArtwork(
                data: data,
                mediaType: "image/jpeg",
                pixelWidth: max(1, Int(pixels.width * image.scale)),
                pixelHeight: max(1, Int(pixels.height * image.scale))
            )
            shared.style.artwork.source = .customImage(assetID: "embedded")
            shared.style.artwork.reference = WFKArtworkReference(
                id: "embedded",
                title: "Custom Image",
                rights: .userProvided
            )
        } else if shared.style.artwork.reference?.rights == .thirdPartyArtwork {
            // Reference only: the receiver resolves the artwork with its own
            // library rights. Nothing is downloaded automatically.
            shared.style.artwork.reference?.localFileName = nil
            shared.style.artwork.reference?.remoteURLString = nil
        }

        let package = WFKDesignSharePackage(design: shared, embeddedArtwork: embedded)
        let data = try WFKDesignCodec.encodeSharePackage(package)
        let base = WFKValidationEngine.sanitizedName(design.name)
        let safeBase = base.replacingOccurrences(of: " ", with: "-")
        let fileName = "\(safeBase)-\(design.id.prefix(8)).\(WFKConstants.designFileExtension)"
        do {
            return try await manager.storage.writeExportFile(data, fileName: fileName)
        } catch let error as WFKError {
            throw error
        } catch {
            throw WFKError.persistenceFailed("The design could not be exported.")
        }
    }

    /// Copies a validated native `.watchface` package into the export folder.
    public func exportNativeFace(id: String, designName: String) async throws -> URL {
        let manager = WFKManager.shared
        guard let descriptor = manager.nativeTemplates.first(where: { $0.id == id }) else {
            throw WFKError.invalidNativeFacePackage("The native template is no longer available.")
        }
        let base = WFKValidationEngine.sanitizedName(designName).replacingOccurrences(of: " ", with: "-")
        return try await manager.storage.prepareNativeExport(
            fileName: descriptor.fileName,
            exportName: "\(base)-\(descriptor.fileName)"
        )
    }

    /// Cleaning helper used by sheets after sharing finishes.
    public func discardExport(at url: URL) async {
        await WFKManager.shared.storage.removeExportFile(at: url)
    }
}
