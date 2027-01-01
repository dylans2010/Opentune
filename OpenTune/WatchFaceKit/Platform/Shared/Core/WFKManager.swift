import Foundation
import WatchFaceKitCore
import Combine

/// Central state for Create Watch Face.
///
/// Local-first: designs, settings and favorites live on disk and work offline.
/// WatchConnectivity delivery is a separate best-effort layer driven by the
/// platform adapter through `WFKWatchConnectivityAdapter`; this manager only
/// records changes in the durable outbox and applies remote changes.
///
/// Feature flag: reads `availability` (`WFKFeatureAvailability`). When the flag
/// is off, mutations throw `WFKError.featureDisabled`, entry points stay
/// hidden, and saved designs remain untouched on disk.
@MainActor
public final class WFKManager: ObservableObject {
    public static let shared = WFKManager()

    @Published public private(set) var designs: [WFKWatchFace] = []
    @Published public private(set) var nativeTemplates: [WFKNativeTemplateDescriptor] = []
    /// Native templates whose local resource passed availability, checksum and
    /// compatibility checks in `WFKNativeTemplateManager`. Presets become
    /// natively installable only from this validated list; registry entries
    /// alone never turn on native installation.
    @Published public private(set) var validatedNativeTemplates: [WFKNativeTemplateDescriptor] = []
    @Published public private(set) var configuration: WFKConfiguration = WFKConfiguration()
    @Published public private(set) var featureEnabled: Bool = false
    @Published public private(set) var isLoaded: Bool = false
    @Published public private(set) var lastError: WFKError?
    @Published public private(set) var syncStatusMessage: String?
    @Published public private(set) var isSyncing: Bool = false

    public let storage: WFKStorageManager
    public let cache: WFKCacheManager
    public let sync: WFKSyncManager
    public var availability: WFKFeatureAvailability = .disabled

    /// Platform hooks. The iOS integration sends changes to the watch; the
    /// watch integration refreshes the App Group snapshot and timelines.
    public var onDesignsChanged: (() -> Void)?
    public var onConfigurationChanged: (() -> Void)?
    public var onFeatureStateChanged: (() -> Void)?
    /// Called after imported or removed native template metadata changes so
    /// the native template manager can re-resolve presets.
    public var onNativeTemplatesChanged: (() -> Void)?
    /// Called by `clearCaches()` so downloaded template files are removed too.
    public var onClearTemplateCache: (@MainActor () async -> Void)?

    private var started = false

    public init(storage: WFKStorageManager? = nil, cache: WFKCacheManager = .shared) {
        let storage = storage ?? WFKStorageManager()
        self.storage = storage
        self.cache = cache
        self.sync = WFKSyncManager(outboxURL: storage.outboxURL)
    }

    // MARK: Lifecycle

    /// Loads persisted state. Safe to call repeatedly; only the first call
    /// reads disk. Always refreshes the feature flag state.
    public func start(availability: WFKFeatureAvailability) async {
        self.availability = availability
        refreshFeatureState()
        guard !started else { return }
        started = true
        do {
            try await storage.prepare()
        } catch {
            lastError = (error as? WFKError) ?? .persistenceFailed("Watch Face storage is unavailable.")
        }
        do {
            let document = try await storage.loadDocument()
            designs = document.designs
            nativeTemplates = document.nativeTemplates
        } catch let error as WFKError {
            lastError = error
        } catch {
            lastError = .persistenceFailed("Saved watch faces could not be loaded.")
        }
        configuration = await storage.loadConfiguration()
        await sync.load()
        isLoaded = true
    }

    /// Re-evaluates the injected feature availability provider.
    public func refreshFeatureState() {
        let enabled = availability.isEnabled
        guard enabled != featureEnabled else { return }
        featureEnabled = enabled
        onFeatureStateChanged?()
    }

    private func requireEnabled() throws {
        guard featureEnabled else { throw WFKError.featureDisabled }
    }

    // MARK: Catalogue

    public var templateEngine: WFKTemplateEngine {
        WFKTemplateEngine(nativeTemplates: validatedNativeTemplates)
    }

    /// Replaces the validated native template list computed by
    /// `WFKNativeTemplateManager`. When the feature is off, no template is
    /// offered for native installation.
    public func setValidatedNativeTemplates(_ templates: [WFKNativeTemplateDescriptor]) {
        let list = featureEnabled ? templates : []
        guard list != validatedNativeTemplates else { return }
        validatedNativeTemplates = list
    }

    public var templates: [WFKFaceTemplate] {
        templateEngine.templates
    }

    public func template(id: String) -> WFKFaceTemplate? {
        templateEngine.template(id: id)
    }

    public func design(id: String) -> WFKWatchFace? {
        designs.first { $0.id == id }
    }

    public func validate(_ design: WFKWatchFace) -> WFKValidationReport {
        WFKValidationEngine.validate(design, templates: templates)
    }

    // MARK: Saving

    private func persist(designs updated: [WFKWatchFace], templates updatedTemplates: [WFKNativeTemplateDescriptor]? = nil) async throws {
        let document = WFKDesignStoreDocument(designs: updated, nativeTemplates: updatedTemplates ?? nativeTemplates)
        do {
            try await storage.saveDocument(document)
        } catch let error as WFKError {
            throw error
        } catch {
            throw WFKError.persistenceFailed("Your watch faces could not be saved.")
        }
    }

    /// Creates or updates a design. Saving a Listenify design never installs
    /// or changes anything on Apple Watch.
    @discardableResult
    public func save(_ input: WFKWatchFace) async throws -> WFKWatchFace {
        try requireEnabled()
        let engine = templateEngine
        guard let template = engine.template(id: input.templateID) else {
            throw WFKError.unsupportedFaceTemplate(input.templateID)
        }
        let now = Date()
        var design = input
        if design.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            design.id = UUID().uuidString
        }
        design.schemaVersion = WFKConstants.schemaVersion
        let trimmedName = design.name.trimmingCharacters(in: .whitespacesAndNewlines)
        design.name = WFKValidationEngine.validateName(trimmedName).isValid
            ? trimmedName
            : WFKValidationEngine.sanitizedName(trimmedName)
        design.style.palette = design.style.palette.ensuringContrast()
        design.templateName = template.displayName
        // Native claims are always re-derived from the validated registry so
        // a saved design can never advertise an installation path the
        // template registry does not back. Passing a device records native
        // readiness only when that device is known to be compatible.
        design.compatibility = WFKCompatibilityEngine.compatibilityMetadata(
            template: template,
            device: WFKDeviceManager.shared.connectedWatch,
            now: now
        )

        if let existing = designs.first(where: { $0.id == design.id }) {
            design.createdAt = min(existing.createdAt, now)
            design.modifiedAt = max(now, existing.modifiedAt.addingTimeInterval(0.001))
            design.revision = existing.revision &+ 1
        } else {
            guard designs.count < WFKConstants.maxSavedDesigns else {
                throw WFKError.persistenceFailed("You can keep up to \(WFKConstants.maxSavedDesigns) saved watch faces. Delete one to save another.")
            }
            design.createdAt = now
            design.modifiedAt = now
            design.revision = 1
            design.name = WFKValidationEngine.uniqueName(design.name, existing: designs.map(\.name))
        }

        let report = WFKValidationEngine.validate(design, templates: engine.templates)
        guard report.isValid else {
            let first = report.firstError
            if first?.field == "templateID" {
                throw WFKError.unsupportedFaceTemplate(design.templateID)
            }
            if let field = first?.field, field.hasPrefix("artwork") {
                throw WFKError.missingArtwork(first?.message ?? "This watch face needs artwork.")
            }
            if let field = first?.field, field.hasPrefix("complications") {
                throw WFKError.invalidComplicationAssignment(first?.message ?? "A complication does not fit this watch face.")
            }
            throw WFKError.corruptedConfiguration(first?.message ?? "This watch face is not valid.")
        }

        design.syncState = configuration.preferences.syncSavedDesigns ? .pending : .localOnly
        var updated = designs.filter { $0.id != design.id }
        updated.insert(design, at: 0)
        updated.sort { lhs, rhs in
            lhs.modifiedAt != rhs.modifiedAt ? lhs.modifiedAt > rhs.modifiedAt : lhs.id < rhs.id
        }
        try await persist(designs: updated)
        designs = updated
        if configuration.preferences.syncSavedDesigns {
            await sync.enqueue(WFKSyncMessage(kind: .designUpsert, design: design, designID: design.id))
        }
        onDesignsChanged?()
        return design
    }

    /// Deletes a saved Listenify configuration. It never removes anything
    /// from the Apple Watch: the confirmation copy in the UI says so too.
    public func delete(id: String) async throws {
        try requireEnabled()
        guard let index = designs.firstIndex(where: { $0.id == id }) else { return }
        let removed = designs[index]
        var updated = designs
        updated.remove(at: index)
        try await persist(designs: updated)
        designs = updated
        if let fileName = removed.style.artwork.reference?.localFileName,
           !updated.contains(where: { $0.style.artwork.reference?.localFileName == fileName }) {
            await storage.removeArtwork(fileName: fileName)
            await storage.removeGroupArtwork(fileName: fileName)
        }
        await sync.enqueue(WFKSyncMessage(kind: .designDelete, designID: id, designIDs: [id]))
        onDesignsChanged?()
    }

    @discardableResult
    public func duplicate(id: String) async throws -> WFKWatchFace? {
        try requireEnabled()
        guard let original = designs.first(where: { $0.id == id }) else { return nil }
        var copy = original
        copy.id = UUID().uuidString
        copy.name = WFKValidationEngine.uniqueName("\(original.name) Copy", existing: designs.map(\.name))
        copy.isFavorite = false
        copy.revision = 0
        return try await save(copy)
    }

    @discardableResult
    public func rename(id: String, to name: String) async throws -> WFKWatchFace? {
        try requireEnabled()
        guard let existing = designs.first(where: { $0.id == id }) else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let report = WFKValidationEngine.validateName(trimmed)
        guard report.isValid else {
            throw WFKError.corruptedConfiguration(report.firstError?.message ?? "Enter a valid name.")
        }
        var copy = existing
        copy.name = trimmed
        return try await save(copy)
    }

    @discardableResult
    public func toggleFavorite(id: String) async throws -> WFKWatchFace? {
        try requireEnabled()
        guard let existing = designs.first(where: { $0.id == id }) else { return nil }
        var copy = existing
        copy.isFavorite.toggle()
        return try await save(copy)
    }

    // MARK: Configuration

    /// Applies and persists Watch Face Settings. Changes are queued for the
    /// watch so privacy, favorites and editor preferences match.
    public func updateConfiguration(_ mutate: (inout WFKConfiguration) -> Void) async {
        guard featureEnabled else { return }
        var updated = configuration
        mutate(&updated)
        updated.schemaVersion = WFKConstants.schemaVersion
        do {
            try await storage.saveConfiguration(updated)
        } catch let error as WFKError {
            lastError = error
            return
        } catch {
            lastError = .persistenceFailed("Watch Face settings could not be saved.")
            return
        }
        configuration = updated
        await sync.enqueue(WFKSyncMessage(kind: .settingsUpdate, configuration: updated))
        onConfigurationChanged?()
    }

    public func resetEditorPreferences() async {
        await updateConfiguration { $0.resetPreferences() }
    }

    public func setFavoriteTemplate(_ templateID: String, isFavorite: Bool) async {
        guard featureEnabled, templateEngine.template(id: templateID) != nil else { return }
        var list = configuration.favoriteTemplateIDs.filter { $0 != templateID }
        if isFavorite { list.append(templateID) }
        await updateConfiguration { $0.favoriteTemplateIDs = list }
        await sync.enqueue(WFKSyncMessage(kind: .favoriteTemplates, favoriteTemplateIDs: list))
    }

    public func setLastTemplateID(_ templateID: String?) async {
        await updateConfiguration { $0.lastTemplateID = templateID }
    }

    /// Records a surfaced error for the UI without disturbing saved state.
    public func reportError(_ error: WFKError) {
        lastError = error
    }

    public func clearError() {
        lastError = nil
    }

    // MARK: Sync state

    public func markSyncState(_ state: WFKDesignSyncState, for ids: [String]) async {
        guard !ids.isEmpty else { return }
        let targets = Set(ids)
        var updated = designs
        var changed = false
        for index in updated.indices where targets.contains(updated[index].id) && updated[index].syncState != state {
            updated[index].syncState = state
            changed = true
        }
        guard changed else { return }
        do {
            try await persist(designs: updated)
        } catch {
            return
        }
        designs = updated
    }

    /// Merges designs received from the other device (or from an account
    /// restore). The newer modification wins; local-only designs survive
    /// unless `replaceAll` is requested by the watch.
    public func applyRemoteDesigns(_ remote: [WFKWatchFace], replaceAll: Bool = false) async {
        guard featureEnabled else { return }
        var byID: [String: WFKWatchFace] = [:]
        for design in designs { byID[design.id] = design }
        let remoteIDs = Set(remote.map(\.id))
        for design in remote {
            guard WFKValidationEngine.validateStructureReport(design).isValid else { continue }
            if let existing = byID[design.id] {
                guard design.modifiedAt > existing.modifiedAt else { continue }
                var copy = design
                copy.syncState = .synced
                byID[design.id] = copy
            } else {
                if replaceAll {
                    byID[design.id] = {
                        var copy = design
                        copy.syncState = .synced
                        return copy
                    }()
                } else if byID.count < WFKConstants.maxSavedDesigns {
                    var copy = design
                    copy.syncState = .synced
                    byID[design.id] = copy
                }
            }
        }
        var updated = Array(byID.values)
        if replaceAll {
            updated = updated.filter { remoteIDs.contains($0.id) || $0.syncState == .localOnly }
        }
        updated.sort { lhs, rhs in
            lhs.modifiedAt != rhs.modifiedAt ? lhs.modifiedAt > rhs.modifiedAt : lhs.id < rhs.id
        }
        guard updated.map(\.id) != designs.map(\.id) || updated != designs else { return }
        do {
            try await persist(designs: updated)
        } catch {
            return
        }
        designs = updated
        onDesignsChanged?()
    }

    public func applyRemoteDelete(ids: [String]) async {
        guard featureEnabled, !ids.isEmpty else { return }
        let targets = Set(ids)
        let updated = designs.filter { !targets.contains($0.id) }
        guard updated.count != designs.count else { return }
        do {
            try await persist(designs: updated)
        } catch {
            return
        }
        designs = updated
        onDesignsChanged?()
    }

    public func applyRemoteConfiguration(_ remote: WFKConfiguration) async {
        guard featureEnabled else { return }
        var merged = remote
        merged.lastTemplateID = configuration.lastTemplateID
        merged.schemaVersion = WFKConstants.schemaVersion
        do {
            try await storage.saveConfiguration(merged)
        } catch {
            return
        }
        configuration = merged
        onConfigurationChanged?()
    }

    // MARK: Native templates

    /// Registers a validated `.watchface` package that is already stored in
    /// the native folder. Only files exported from Apple's Watch app or
    /// supplied by a developer should reach this call.
    public func registerNativeTemplate(_ descriptor: WFKNativeTemplateDescriptor) async throws {
        try requireEnabled()
        guard WFKPackageValidator.isSafeFileName(descriptor.fileName),
              descriptor.fileName.lowercased().hasSuffix(".\(WFKConstants.nativeFaceExtension)"),
              descriptor.fileSizeBytes > 0 else {
            throw WFKError.invalidNativeFacePackage("The template descriptor is not valid.")
        }
        guard await storage.nativeTemplateExists(fileName: descriptor.fileName) else {
            throw WFKError.invalidNativeFacePackage("The watch face package is missing.")
        }
        var updated = nativeTemplates.filter { $0.id != descriptor.id }
        updated.append(descriptor)
        updated.sort { $0.id < $1.id }
        try await persist(designs: designs, templates: updated)
        nativeTemplates = updated
        onNativeTemplatesChanged?()
        onDesignsChanged?()
    }

    public func removeNativeTemplate(id: String) async {
        guard let descriptor = nativeTemplates.first(where: { $0.id == id }) else { return }
        let updated = nativeTemplates.filter { $0.id != id }
        do {
            try await persist(designs: designs, templates: updated)
        } catch {
            return
        }
        nativeTemplates = updated
        await storage.removeNativeTemplate(fileName: descriptor.fileName)
        onNativeTemplatesChanged?()
        onDesignsChanged?()
    }

    // MARK: Cache

    public func clearCaches() async -> Int64 {
        await cache.removeAll()
        await onClearTemplateCache?()
        let freed = await storage.clearCaches()
        return freed
    }

    public func cacheUsage() async -> Int64 {
        let disk = await storage.cacheUsage()
        let memory = await cache.metrics().bytes
        return disk + Int64(memory)
    }
}
