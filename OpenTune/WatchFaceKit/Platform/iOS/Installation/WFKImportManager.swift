import Foundation
import WatchFaceKitCore
import UIKit

/// A file waiting for the user's decision. Nothing is saved or registered
/// until the user confirms in the preview sheet.
public struct WFKImportPreview: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case listenifyDesign
        case nativeWatchFace

        public var title: String {
            switch self {
            case .listenifyDesign: return "Listenify Watch Face Design"
            case .nativeWatchFace: return "Native Apple Watch Face File"
            }
        }
    }

    public let id = UUID()
    public let kind: Kind
    public let design: WFKWatchFace?
    public let package: WFKDesignSharePackage?
    public let native: WFKValidatedNativeFace?
    public let nativeStagedURL: URL?
}

/// Validates and imports `.listenifyface` and `.watchface` files.
///
/// Security rules:
/// - Size limits and safe-path checks come from `WFKPackageValidator`.
/// - `.listenifyface` files are decoded and validated before preview; remote
///   artwork is never downloaded, and embedded artwork must be a small
///   JPEG/PNG.
/// - `.watchface` packages are never inspected or rewritten; they are only
///   stored and offered to ClockKit on the watch after explicit confirmation.
@MainActor
public final class WFKImportManager: ObservableObject {
    public static let shared = WFKImportManager()

    @Published public var pendingPreview: WFKImportPreview?
    @Published public private(set) var lastError: WFKError?
    @Published public private(set) var isImporting = false

    private init() {}

    public func dismiss() {
        if let staged = pendingPreview?.nativeStagedURL {
            Task { await WFKManager.shared.storage.removeIncomingFile(at: staged) }
        }
        pendingPreview = nil
    }

    public func clearError() {
        lastError = nil
    }

    /// Reads and validates a file. Returns the preview on success and stores a
    /// structured error otherwise. The preview is also published so the root
    /// sheet can present it.
    @discardableResult
    public func importFile(at url: URL) async -> WFKImportPreview? {
        guard !isImporting else { return nil }
        isImporting = true
        defer { isImporting = false }
        lastError = nil
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let ext = url.pathExtension.lowercased()
            if ext == WFKConstants.designFileExtension {
                let package = try WFKPackageValidator.readDesignShareFile(at: url)
                let preview = WFKImportPreview(
                    kind: .listenifyDesign,
                    design: package.design,
                    package: package,
                    native: nil,
                    nativeStagedURL: nil
                )
                pendingPreview = preview
                return preview
            } else if ext == WFKConstants.nativeFaceExtension {
                let validated = try WFKPackageValidator.validateNativeWatchFace(at: url)
                let staged = try await WFKManager.shared.storage.stageIncomingFile(from: url)
                let preview = WFKImportPreview(
                    kind: .nativeWatchFace,
                    design: nil,
                    package: nil,
                    native: validated,
                    nativeStagedURL: staged
                )
                pendingPreview = preview
                return preview
            } else {
                throw WFKError.importRejected("Listenify cannot open this file type.")
            }
        } catch let error as WFKError {
            lastError = error
            return nil
        } catch {
            lastError = .importRejected("The file could not be read.")
            return nil
        }
    }

    public func report(_ error: WFKError) {
        lastError = error
    }

    /// Saves an imported Listenify design as a new local face. The template
    /// must exist in this build; embedded user artwork is re-processed to watch
    /// size before it is stored.
    @discardableResult
    public func confirmSave(preview: WFKImportPreview) async throws -> WFKWatchFace {
        guard let imported = preview.design else {
            throw WFKError.importRejected("The import preview has no design.")
        }
        let manager = WFKManager.shared
        let engine = manager.templateEngine
        guard let template = engine.template(id: imported.templateID) else {
            throw WFKError.unsupportedFaceTemplate(imported.templateID)
        }
        var design = imported.sanitizedCopyForSharing()
        design.id = UUID().uuidString
        design.createdAt = Date()
        design.modifiedAt = design.createdAt
        design.revision = 0
        design.isFavorite = false
        design.syncState = .localOnly
        design.schemaVersion = WFKConstants.schemaVersion
        // Imported designs always start as Listenify in-app designs. Native
        // installation requires a validated template registered on this device.
        design.compatibility = WFKCompatibilityEngine.compatibilityMetadata(template: template, device: WFKDeviceManager.shared.connectedWatch)
        design.name = WFKValidationEngine.uniqueName(imported.name, existing: manager.designs.map(\.name))
        design.complications = design.complications.filter { template.supports(slot: $0.slot) && WFKValidationEngine.isCompatible($0.kind, with: $0.slot) }

        if let embedded = preview.package?.embeddedArtwork, embedded.isValid,
           let prepared = await WFKArtworkEngine.shared.prepare(data: embedded.data, cacheKey: "import-\(embedded.data.count)", configuration: design.style.artwork) {
            guard let stored = try? await manager.storage.storeArtwork(prepared.data, fileName: nil) else {
                throw WFKError.persistenceFailed("The embedded artwork could not be stored.")
            }
            design.style.artwork.source = .customImage(assetID: "imported")
            design.style.artwork.reference = WFKArtworkReference(
                id: "imported-\(design.id.prefix(8))",
                title: "Imported Artwork",
                localFileName: stored,
                rights: .userProvided
            )
            if manager.configuration.preferences.automaticArtworkColorExtraction,
               design.style.palette.isAutomatic,
               let palette = WFKArtworkEngine.palette(from: prepared.data) {
                design.style.palette = palette
            }
        } else if design.style.artwork.reference?.rights == .thirdPartyArtwork {
            // Artwork is not redistributed: the receiver chooses a song again.
            design.style.artwork.source = .none
            design.style.artwork.reference = nil
            design.style.artwork.dynamicArtwork = false
        }
        return try await manager.save(design)
    }

    /// Registers a validated `.watchface` package against a preset. The file
    /// stays untouched; only ClockKit will read it.
    @discardableResult
    public func confirmNativeImport(preview: WFKImportPreview, presetID: String, displayName: String? = nil) async throws -> WFKNativeTemplateDescriptor {
        guard let staged = preview.nativeStagedURL, let validated = preview.native else {
            throw WFKError.invalidNativeFacePackage("The staged watch face package is missing.")
        }
        let manager = WFKManager.shared
        guard manager.templateEngine.template(id: presetID) != nil else {
            throw WFKError.unsupportedFaceTemplate(presetID)
        }
        let fingerprint = try WFKTemplateIntegrityValidator.fingerprint(at: staged)
        let fileName = "imported-\(UUID().uuidString.lowercased()).\(WFKConstants.nativeFaceExtension)"
        let stored = try await manager.storage.storeNativeTemplateFile(from: staged, fileName: fileName)
        let templateName = displayName ?? manager.template(id: presetID)?.displayName ?? "Watch Face"
        let descriptor = WFKNativeTemplateDescriptor(
            id: UUID().uuidString,
            presetID: presetID,
            displayName: templateName,
            fileName: stored,
            fileSizeBytes: fingerprint.sizeBytes,
            origin: .userImported,
            presetIDs: [presetID],
            faceFamily: .other,
            resourceVersion: 1,
            distributionSource: .userImported,
            sha256: fingerprint.sha256,
            validationStatus: .unvalidated,
            restrictions: WFKNativeTemplateRestrictions(
                requiresAppStoreDistribution: false,
                requiresPhysicalDeviceValidation: true,
                notes: ["Imported from a .watchface file exported by Apple's Watch app. Listenify verified file presence, size and checksum only; Apple Watch validates the face contents when added."]
            ),
            releaseStatus: .published
        )
        try await manager.registerNativeTemplate(descriptor)
        await manager.storage.removeIncomingFile(at: staged)
        pendingPreview = nil
        await WFKNativeTemplateManager.shared.revalidate()
        return descriptor
    }
}
