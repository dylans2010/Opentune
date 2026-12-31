import Foundation
import WatchFaceKitCore
import SwiftUI
import UIKit

/// State and actions of one editor session. Changes update the preview
/// immediately; validation is debounced, artwork work is cancellable, and the
/// in-flight save task is tracked so duplicate taps cannot save twice.
@MainActor
public final class WFKCreationEngine: ObservableObject {
    @Published public var draft: WFKWatchFace
    @Published public private(set) var template: WFKFaceTemplate
    @Published public private(set) var validation: WFKValidationReport = .valid
    @Published public private(set) var isPreparingArtwork = false
    @Published public private(set) var artworkImage: UIImage?
    @Published public private(set) var artworkNotice: String?
    @Published public private(set) var isSaving = false
    @Published public private(set) var lastSaved: WFKWatchFace?
    @Published public var notice: String?

    public let device: WFKDeviceProfile?
    private let manager: WFKManager
    private var validationTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?

    public init(
        template: WFKFaceTemplate,
        name: String? = nil,
        device: WFKDeviceProfile? = WFKDeviceManager.shared.connectedWatch,
        existing: WFKWatchFace? = nil,
        manager: WFKManager = .shared
    ) {
        self.template = template
        self.device = device
        self.manager = manager
        if let existing {
            var copy = existing
            if copy.templateID != template.id {
                copy.templateID = template.id
            }
            self.draft = copy
            if let fileName = copy.style.artwork.reference?.localFileName,
               let url = manager.storage.artworkURL(fileName: fileName),
               let data = try? Data(contentsOf: url) {
                self.artworkImage = UIImage(data: data)
            }
        } else {
            let baseName = name ?? WFKValidationEngine.uniqueName(template.displayName, existing: manager.designs.map(\.name))
            self.draft = WFKWatchFace(
                name: baseName,
                templateID: template.id,
                style: template.preview.style,
                complications: WFKFaceDefaults.complications(for: template),
                compatibility: WFKCompatibilityEngine.compatibilityMetadata(template: template, device: device),
                templateName: template.displayName
            )
        }
        scheduleValidation()
    }

    /// Cancels debounced validation and any in-flight artwork work. Called by
    /// the editor when it disappears.
    public func cancelWork() {
        validationTask?.cancel()
        artworkTask?.cancel()
    }

    // MARK: Editing

    /// Applies a change and schedules debounced validation.
    public func mutate(_ body: (inout WFKWatchFace) -> Void) {
        body(&draft)
        draft.style.palette = draft.style.palette.clampedToValidRanges()
        scheduleValidation()
    }

    public func updateStyle(_ body: (inout WFKFaceStyle) -> Void) {
        mutate { face in body(&face.style) }
    }

    /// Hides an unsupported customization option if a template is switched.
    public func applyTemplate(_ newTemplate: WFKFaceTemplate) {
        template = newTemplate
        draft.templateID = newTemplate.id
        draft.templateName = newTemplate.displayName
        let supported = Set(newTemplate.complicationSlots)
        draft.complications = draft.complications.filter { supported.contains($0.slot) && WFKValidationEngine.isCompatible($0.kind, with: $0.slot) && newTemplate.supports(slot: $0.slot) }
        if !newTemplate.supports(option: .artworkSelection) && !newTemplate.artworkCapabilities.supportsGeneratedPalette {
            draft.style.artwork = .none
        }
        draft.compatibility = WFKCompatibilityEngine.compatibilityMetadata(template: newTemplate, device: device)
        scheduleValidation()
    }

    private func scheduleValidation() {
        validationTask?.cancel()
        let snapshot = draft
        validationTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let report = await MainActor.run { () -> WFKValidationReport in
                guard let self else { return .valid }
                return self.manager.validate(snapshot)
            }
            guard !Task.isCancelled else { return }
            self?.validation = report
        }
    }

    public func validateNow() {
        validation = manager.validate(draft)
    }

    // MARK: Complications

    /// Validates family compatibility before assigning. Returns false when the
    /// position or complication family is not supported.
    @discardableResult
    public func assignComplication(_ kind: WFKComplicationKind?, for slot: WFKComplicationSlot) -> Bool {
        guard template.supports(slot: slot) else {
            notice = "\(template.displayName) has no \(slot.title) position."
            return false
        }
        if let kind {
            guard WFKValidationEngine.isCompatible(kind, with: slot) else {
                let needed = kind.supportedFamilies.map(\.title).joined(separator: " or ")
                notice = "\(kind.title) needs a \(needed) position, not \(slot.family.title)."
                return false
            }
        }
        notice = nil
        mutate { $0.complications = $0.complications.setting(kind, for: slot) }
        return true
    }

    public func removeAllComplications() {
        mutate { $0.complications = [] }
    }

    // MARK: Artwork

    /// Resolves, processes and stores artwork for the design. Palette
    /// extraction follows Watch Face Settings.
    public func applyArtwork(_ candidate: WFKArtworkCandidate) async {
        artworkTask?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performArtworkApply(candidate)
        }
        artworkTask = task
        await task.value
    }

    private func performArtworkApply(_ candidate: WFKArtworkCandidate) async {
        isPreparingArtwork = true
        artworkNotice = nil
        defer { isPreparingArtwork = false }

        if candidate.source.kind == .generatedPalette {
            let seed: String
            if case .generatedPalette(let value) = candidate.source, !value.isEmpty {
                seed = value
            } else {
                seed = draft.id
            }
            let palette = candidate.palette ?? WFKColorPalette.seeded(seed)
            mutate { face in
                face.style.palette = palette
                face.style.artwork.source = .generatedPalette(seed: seed)
                face.style.artwork.reference = nil
                face.style.artwork.dynamicArtwork = false
            }
            artworkImage = nil
            artworkNotice = "Generated a palette for this face."
            return
        }

        guard template.artworkCapabilities.supportsArtwork else {
            artworkNotice = "\(template.displayName) does not use artwork. Its colors are fully customizable instead."
            return
        }
        let configuration = draft.style.artwork
        var prepared: WFKPreparedArtwork?
        var cacheKey = candidate.reference?.id ?? "custom"
        if let data = candidate.imageData {
            cacheKey = "custom-\(data.count)-\(candidate.reference?.id ?? "")"
            prepared = await WFKArtworkEngine.shared.prepare(data: data, cacheKey: cacheKey, configuration: configuration)
        } else if let url = candidate.remoteURL {
            cacheKey = url.absoluteString
            prepared = await WFKArtworkEngine.shared.prepare(remoteURL: url, cacheKey: cacheKey, configuration: configuration)
        }
        guard !Task.isCancelled else { return }
        guard let prepared else {
            artworkNotice = "That artwork could not be prepared. Check the connection or choose another song."
            return
        }
        guard let storedName = try? await manager.storage.storeArtwork(prepared.data, fileName: nil) else {
            artworkNotice = "The artwork could not be stored on this iPhone."
            return
        }
        var reference = candidate.reference
        reference?.localFileName = storedName
        reference?.remoteURLString = nil
        if reference == nil {
            reference = WFKArtworkReference(id: "custom-\(storedName)", title: "Custom Image", localFileName: storedName, rights: .userProvided)
        }
        let resolvedReference = reference
        mutate { face in
            face.style.artwork.source = candidate.source
            face.style.artwork.reference = resolvedReference
        }
        artworkImage = UIImage(data: prepared.data)
        if manager.configuration.preferences.automaticArtworkColorExtraction,
           let palette = WFKArtworkEngine.palette(from: prepared.data) {
            mutate { face in
                if face.style.palette.isAutomatic {
                    face.style.palette = palette
                }
            }
        }
        artworkNotice = nil
    }

    /// Re-extracts a palette from stored artwork data. Returns false when no
    /// stored artwork is available.
    @discardableResult
    public func regeneratePaletteFromArtwork() async -> Bool {
        guard let fileName = draft.style.artwork.reference?.localFileName,
              let url = manager.storage.artworkURL(fileName: fileName),
              let data = try? Data(contentsOf: url),
              let palette = WFKArtworkEngine.palette(from: data) else {
            notice = "Choose artwork first, then Listenify can extract colors from it."
            return false
        }
        mutate { $0.style.palette = palette }
        notice = "Colors updated from the artwork."
        return true
    }

    public func clearArtwork() {
        artworkTask?.cancel()
        artworkImage = nil
        artworkNotice = nil
        mutate { face in
            face.style.artwork.source = .none
            face.style.artwork.reference = nil
            face.style.artwork.dynamicArtwork = false
        }
    }

    /// Re-renders the stored artwork with new crop/adjustments. Called when the
    /// user leaves the Color & Artwork editor.
    public func reprocessStoredArtworkIfNeeded() async {
        guard let reference = draft.style.artwork.reference,
              let fileName = reference.localFileName,
              let url = manager.storage.artworkURL(fileName: fileName),
              let original = try? Data(contentsOf: url),
              let processed = await WFKArtworkEngine.shared.prepare(data: original, cacheKey: "reprocess-\(draft.style.artwork.hashValue)", configuration: draft.style.artwork) else {
            return
        }
        guard !Task.isCancelled else { return }
        if let stored = try? await manager.storage.storeArtwork(processed.data, fileName: fileName) {
            mutate { face in
                face.style.artwork.reference?.localFileName = stored
            }
            artworkImage = UIImage(data: processed.data)
        }
    }

    // MARK: Save

    public var canSave: Bool {
        validation.isValid && !isSaving && manager.featureEnabled
    }

    public var errorText: String? {
        guard let first = validation.firstError else { return nil }
        return first.recovery.map { "\(first.message) \($0)" } ?? first.message
    }

    @discardableResult
    public func save() async -> WFKWatchFace? {
        guard !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        validateNow()
        guard validation.isValid else {
            notice = errorText ?? "This watch face is not valid yet."
            return nil
        }
        do {
            let saved = try await manager.save(draft)
            draft = saved
            lastSaved = saved
            notice = "Saved “\(saved.name)” to My Watch Faces."
            return saved
        } catch let error as WFKError {
            notice = [error.errorDescription, error.recoverySuggestion].compactMap { $0 }.joined(separator: " ")
            return nil
        } catch {
            notice = "This watch face could not be saved."
            return nil
        }
    }
}

private extension WFKColorPalette {
    /// Keeps editor sliders inside the ranges validation accepts.
    func clampedToValidRanges() -> WFKColorPalette {
        var copy = self
        copy.primary = primary.clamped
        copy.secondary = secondary.clamped
        copy.accent = accent.clamped
        copy.background = background.clamped
        copy.text = text.clamped
        return copy
    }
}
