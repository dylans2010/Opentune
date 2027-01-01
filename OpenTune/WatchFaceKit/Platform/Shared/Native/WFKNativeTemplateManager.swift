import Foundation
import WatchFaceKitCore
import Combine

/// Locates local template resources for each source: bundled files in the app
/// bundle, downloaded files in the template cache, and imported files in the
/// app's native template folder.
private struct WFKLocalTemplateLocator: WFKNativeTemplateResourceLocating, @unchecked Sendable {
    let cacheDirectory: URL
    let nativeDirectory: URL
    let bundle: Bundle

    func resourceURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        switch descriptor.distributionSource {
        case .bundled:
            return WFKBundleTemplateResourceLocator(bundle: bundle).resourceURL(for: descriptor)
        case .cached:
            guard WFKPackageValidator.isSafeFileName(descriptor.fileName),
                  (descriptor.fileName as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension else {
                return nil
            }
            let url = cacheDirectory.appendingPathComponent(descriptor.fileName)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        case .userImported:
            guard WFKPackageValidator.isSafeFileName(descriptor.fileName),
                  (descriptor.fileName as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension else {
                return nil
            }
            let url = nativeDirectory.appendingPathComponent(descriptor.fileName)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        case .remote:
            return nil
        }
    }

    func previewURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        guard descriptor.distributionSource == .bundled else { return nil }
        return WFKBundleTemplateResourceLocator(bundle: bundle).previewURL(for: descriptor)
    }
}

/// Runs file inspection and fingerprinting off the main actor.
private actor WFKNativeTemplateInspector {
    struct Output: Sendable {
        let reports: [String: WFKNativeTemplateValidationReport]
        let fileURLs: [String: URL]
    }

    func inspect(
        descriptors: [WFKNativeTemplateDescriptor],
        locate: @Sendable (WFKNativeTemplateDescriptor) -> URL?
    ) -> Output {
        var reports: [String: WFKNativeTemplateValidationReport] = [:]
        var urls: [String: URL] = [:]
        for descriptor in descriptors {
            let key = WFKNativeTemplateResolver.candidateKey(for: descriptor)
            let url = descriptor.distributionSource.isLocalResource ? locate(descriptor) : nil
            if let url { urls[key] = url }
            reports[key] = WFKNativeTemplateValidator.inspect(descriptor: descriptor, fileURL: url)
        }
        return Output(reports: reports, fileURLs: urls)
    }

    func fingerprint(at url: URL) throws -> WFKTemplateFingerprint {
        try WFKTemplateIntegrityValidator.fingerprint(at: url)
    }
}

/// Resolves Listenify presets to native `.watchface` templates from all four
/// sources (bundled, downloaded cache, trusted remote catalog, imported user
/// template). It performs automatic, verified template preparation for the
/// installation coordinator so users never source template files themselves.
///
/// Nothing here marks a template validated from metadata alone: every local
/// candidate is inspected against its checksum before the manager publishes
/// validated descriptors to `WFKManager`.
@MainActor
public final class WFKNativeTemplateManager: ObservableObject, WFKNativeTemplatePreparing {
    public static let shared = WFKNativeTemplateManager()

    @Published public private(set) var resolution: WFKNativeTemplateResolution?
    @Published public private(set) var resolutionPresetID: String?
    @Published public private(set) var registryDescriptors: [WFKNativeTemplateDescriptor] = []
    @Published public private(set) var acquisitionCatalog: [WFKNativeTemplateDescriptor] = []
    @Published public private(set) var bundledTemplateCount: Int = 0
    @Published public private(set) var lastRefreshError: String?

    public let distribution: WFKTemplateDistributionManager
    private let inspector = WFKNativeTemplateInspector()
    private let bundle: Bundle
    private let now: () -> Date

    private struct Snapshot: Sendable {
        var descriptors: [WFKNativeTemplateDescriptor] = []
        var inspections: [String: WFKNativeTemplateValidationReport] = [:]
        var fileURLs: [String: URL] = [:]
        var previewURLs: [String: URL] = [:]

        static let empty = Snapshot()
    }

    private var snapshot: Snapshot = .empty
    private var started = false
    private var isApplyingBackfill = false
    private var lastDevice: WFKDeviceProfile?

    public init(
        distribution: WFKTemplateDistributionManager = .shared,
        bundle: Bundle = .main,
        now: @escaping () -> Date = Date.init
    ) {
        self.distribution = distribution
        self.bundle = bundle
        self.now = now
    }

    // MARK: Lifecycle

    /// Installs manager hooks and loads bundled, cached, imported and (when
    /// configured) remote template metadata. Safe to call repeatedly.
    public func start() async {
        guard !started else { return }
        started = true
        let manager = WFKManager.shared
        manager.onNativeTemplatesChanged = { [weak self] in
            Task { @MainActor in await self?.handleTemplatesChanged() }
        }
        manager.onClearTemplateCache = { [weak self] in
            await self?.clearTemplateCache()
        }
        acquisitionCatalog = WFKNativeTemplateCatalog.acquisitionCatalog(bundle: bundle)
        _ = await rebuildSnapshot(forceRemote: false)
    }

    /// Called by the app integration when the feature flag changes. Turning
    /// the feature off clears native installation availability without
    /// touching saved designs or downloaded files.
    public func featureStateChanged() async {
        if WFKManager.shared.featureEnabled {
            if !started { await start() } else { _ = await rebuildSnapshot(forceRemote: false) }
        } else {
            WFKManager.shared.setValidatedNativeTemplates([])
            snapshot = .empty
            registryDescriptors = []
            resolution = nil
            resolutionPresetID = nil
            lastDevice = nil
        }
    }

    // MARK: Preparation (WFKNativeTemplatePreparing)

    /// Resolves the preset, automatically downloads a published template when
    /// no local copy exists, verifies it and reports preparation stages.
    public func prepare(
        presetID: String,
        device: WFKDeviceProfile?,
        onStage: @escaping @MainActor @Sendable (WFKNativePreparationStage) -> Void
    ) async throws -> WFKNativeTemplateResolution {
        guard WFKManager.shared.featureEnabled else { throw WFKError.featureDisabled }
        if !started { await start() }
        try Task.checkCancellation()
        onStage(.resolvingTemplate)
        resolutionPresetID = presetID
        lastDevice = device

        var snapshot = await rebuildSnapshot(forceRemote: false)
        try Task.checkCancellation()
        onStage(.checkingCompatibility)
        var current = resolve(presetID: presetID, device: device, using: snapshot)
        resolution = current
        try Task.checkCancellation()
        onStage(.checkingLocalResources)
        try Task.checkCancellation()

        if current.status == .downloadRequired, current.source == .remote, let remote = current.template {
            let progressCancellable = distribution.$downloadProgress.sink { progress in
                onStage(.downloadingTemplate(progress: progress))
            }
            defer { progressCancellable.cancel() }
            do {
                _ = try await distribution.downloadTemplate(remote)
                try Task.checkCancellation()
                onStage(.validatingTemplate)
                snapshot = await rebuildSnapshot(forceRemote: false, fetchRemoteManifest: false)
                try Task.checkCancellation()
                current = resolve(presetID: presetID, device: device, using: snapshot)
            } catch {
                if error is CancellationError || Task.isCancelled {
                    throw CancellationError()
                }
                // Offline or failed download: use a validated local copy of any
                // source (bundled, cached or imported) when one exists.
                let fallback = WFKNativeTemplateResolver.resolve(
                    presetID: presetID,
                    device: device,
                    descriptors: snapshot.descriptors,
                    inspections: snapshot.inspections,
                    fileURLs: snapshot.fileURLs,
                    remoteDownloadAllowed: false,
                    now: now()
                )
                if fallback.isInstallable {
                    current = fallback
                } else {
                    throw error
                }
            }
        } else {
            onStage(.validatingTemplate)
        }

        try Task.checkCancellation()
        if resolutionPresetID == presetID {
            resolution = current
        }
        return current
    }

    // MARK: Resolution queries

    /// Resolves a preset against the current registry snapshot without
    /// triggering network or download work. Used for alternatives and
    /// diagnostics.
    public func resolution(for presetID: String, device: WFKDeviceProfile?) -> WFKNativeTemplateResolution {
        resolve(presetID: presetID, device: device, using: snapshot)
    }

    /// Compatible candidates other than the resolved primary candidate, for
    /// the "other compatible designs" section of the installation screen.
    public func alternativeCandidates(for presetID: String, device: WFKDeviceProfile?) -> [WFKNativeTemplateCandidateEvaluation] {
        let result = resolution(for: presetID, device: device)
        let selectedKey = result.template.map { WFKNativeTemplateResolver.candidateKey(for: $0) }
        return result.candidates.filter { candidate in
            candidate.id != selectedKey
                && candidate.availability != .incompatible
                && candidate.availability != .revoked
                && candidate.availability != .missingChecksum
                && candidate.availability != .integrityFailure
                && candidate.availability != .invalidResource
        }
    }

    /// Preview image URL bundled with a template, when one exists.
    public func previewURL(for descriptor: WFKNativeTemplateDescriptor) -> URL? {
        snapshot.previewURLs[descriptor.id]
    }

    // MARK: Maintenance

    /// Refreshes every source and re-validates local resources.
    @discardableResult
    public func refresh(forceRemote: Bool = false) async -> [WFKNativeTemplateDescriptor] {
        let snapshot = await rebuildSnapshot(forceRemote: forceRemote)
        return snapshot.descriptors
    }

    /// Clears downloaded templates and the manifest cache, then rebuilds.
    public func clearTemplateCache() async {
        await distribution.clearTemplateCache()
        _ = await rebuildSnapshot(forceRemote: false)
    }

    /// Revalidates local template files without forcing a catalog refresh.
    public func revalidate() async {
        _ = await rebuildSnapshot(forceRemote: false, fetchRemoteManifest: false)
    }

    /// Removes one cached template and revalidates. Next preparation downloads
    /// a fresh copy from the trusted catalog.
    public func removeCachedTemplate(id: String) async {
        await distribution.cacheManager.removeDescriptor(id: id)
        _ = await rebuildSnapshot(forceRemote: false, fetchRemoteManifest: false)
    }

    /// Developer-only helper: registers a `.watchface` file picked from Files
    /// or the developer's Mac for a preset. The file still goes through the
    /// normal checksum and compatibility validation.
    @discardableResult
    public func importDeveloperTemplate(from url: URL, presetID: String) async throws -> WFKNativeTemplateDescriptor {
        guard WFKManager.shared.featureEnabled else { throw WFKError.featureDisabled }
        guard WFKPresetCatalog.all.contains(where: { $0.id == presetID }) else {
            throw WFKError.unsupportedFaceTemplate(presetID)
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard WFKPackageValidator.isSafeFileName(url.lastPathComponent),
              url.pathExtension.lowercased() == WFKConstants.nativeFaceExtension else {
            throw WFKError.importRejected("Choose a .watchface file exported from Apple's Watch app.")
        }
        let fingerprint = try WFKTemplateIntegrityValidator.fingerprint(at: url)
        let fileName = "developer-\(UUID().uuidString.lowercased()).\(WFKConstants.nativeFaceExtension)"
        let stored = try await WFKManager.shared.storage.storeNativeTemplateFile(from: url, fileName: fileName)
        let name = WFKPresetCatalog.all.first(where: { $0.id == presetID })?.displayName ?? "Watch Face"
        let descriptor = WFKNativeTemplateDescriptor(
            id: "com.listenify.dev.\(UUID().uuidString.lowercased())",
            presetID: presetID,
            displayName: "\(name) (Developer Template)",
            fileName: stored,
            fileSizeBytes: fingerprint.sizeBytes,
            origin: .userImported,
            presetIDs: [presetID],
            faceFamily: .other,
            resourceVersion: 1,
            distributionSource: .userImported,
            sha256: fingerprint.sha256,
            validationStatus: .unvalidated,
            releaseStatus: .published
        )
        try await WFKManager.shared.registerNativeTemplate(descriptor)
        _ = await rebuildSnapshot(forceRemote: false, fetchRemoteManifest: false)
        return descriptor
    }

    // MARK: Diagnostics

    public func diagnostics(
        presetID: String?,
        state: WFKNativeInstallationState,
        device: WFKDeviceProfile?
    ) -> WFKNativeInstallationDiagnosticsSnapshot {
        let resolved: WFKNativeTemplateResolution?
        if let presetID {
            resolved = resolve(presetID: presetID, device: device, using: snapshot)
        } else {
            resolved = resolution
        }
        return WFKNativeInstallationDiagnosticsBuilder.snapshot(
            presetID: presetID,
            resolution: resolved,
            state: state,
            device: device,
            featureEnabled: WFKManager.shared.featureEnabled,
            registryCount: registryDescriptors.count,
            downloadProgress: distribution.downloadProgress,
            complicationRegistrationStatus: WFKNativeTemplateManager.complicationRegistrationStatus(bundle: bundle),
            now: now()
        )
    }

    public static func complicationRegistrationStatus(bundle: Bundle) -> String {
        let fm = FileManager.default
        var candidates: [URL] = []
        let ownPlugIns = bundle.bundleURL.appendingPathComponent("PlugIns", isDirectory: true)
        if let inner = try? fm.contentsOfDirectory(at: ownPlugIns, includingPropertiesForKeys: nil) {
            candidates.append(contentsOf: inner)
        }
        let watchDirectory = bundle.bundleURL.appendingPathComponent("Watch", isDirectory: true)
        if let watchApps = try? fm.contentsOfDirectory(at: watchDirectory, includingPropertiesForKeys: nil) {
            for app in watchApps where app.pathExtension == "app" {
                let plugins = app.appendingPathComponent("PlugIns", isDirectory: true)
                if let inner = try? fm.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil) {
                    candidates.append(contentsOf: inner)
                }
            }
        }
        var found: [String] = []
        for plugin in candidates where plugin.pathExtension == "appex" {
            let infoURL = plugin.appendingPathComponent("Info.plist")
            guard let info = NSDictionary(contentsOf: infoURL) as? [String: Any],
                  let extensionInfo = info["NSExtension"] as? [String: Any],
                  let point = extensionInfo["NSExtensionPointIdentifier"] as? String,
                  point == "com.apple.widgetkit-extension" else { continue }
            found.append(info["CFBundleIdentifier"] as? String ?? plugin.lastPathComponent)
        }
        if found.isEmpty {
            return "not found in bundle"
        }
        return "present: " + found.sorted().joined(separator: ", ")
    }

    // MARK: Private: snapshot building

    private func handleTemplatesChanged() async {
        guard !isApplyingBackfill else { return }
        guard WFKManager.shared.featureEnabled else { return }
        _ = await rebuildSnapshot(forceRemote: false, fetchRemoteManifest: false)
    }

    private func rebuildSnapshot(forceRemote: Bool, fetchRemoteManifest: Bool = true) async -> Snapshot {
        let manager = WFKManager.shared
        guard manager.featureEnabled else {
            manager.setValidatedNativeTemplates([])
            snapshot = .empty
            registryDescriptors = []
            resolution = nil
            return .empty
        }

        let bundled = bundledDescriptors()
        let cached = await distribution.refreshCachedTemplates()
        if fetchRemoteManifest, distribution.isConfigured {
            _ = await distribution.refreshManifest(forceRefresh: forceRemote)
        }
        let remote = distribution.manifestTemplates
        let imported = await importedDescriptorsWithBackfill()

        let registry = WFKNativeTemplateRegistry(descriptors: bundled + cached + remote + imported)
        let local = registry.descriptors.filter { $0.distributionSource.isLocalResource }
        let locator = WFKLocalTemplateLocator(
            cacheDirectory: distribution.cacheManager.directory,
            nativeDirectory: manager.storage.nativeDirectory,
            bundle: bundle
        )
        let inspected = await inspector.inspect(descriptors: local) { descriptor in
            locator.resourceURL(for: descriptor)
        }

        var previews: [String: URL] = [:]
        for descriptor in registry.descriptors {
            if let url = locator.previewURL(for: descriptor) {
                previews[descriptor.id] = url
            }
        }

        let validated = local.compactMap { descriptor -> WFKNativeTemplateDescriptor? in
            let key = WFKNativeTemplateResolver.candidateKey(for: descriptor)
            guard let report = inspected.reports[key],
                  report.status == .validated,
                  descriptor.releaseStatus != .revoked else {
                return nil
            }
            return descriptor.with(validationStatus: .validated, validatedAt: now())
        }
        manager.setValidatedNativeTemplates(validated)

        let newSnapshot = Snapshot(
            descriptors: registry.descriptors,
            inspections: inspected.reports,
            fileURLs: inspected.fileURLs,
            previewURLs: previews
        )
        snapshot = newSnapshot
        registryDescriptors = registry.descriptors
        bundledTemplateCount = validated.filter { $0.distributionSource == .bundled }.count
        lastRefreshError = distribution.lastError
        if let presetID = resolutionPresetID {
            resolution = resolve(presetID: presetID, device: lastDevice, using: newSnapshot)
        }
        return newSnapshot
    }

    private func bundledDescriptors() -> [WFKNativeTemplateDescriptor] {
        let manifest = WFKNativeTemplateCatalog.bundledManifest(bundle: bundle)
        return manifest.templates.map { descriptor in
            var copy = descriptor
            copy.distributionSource = .bundled
            copy.origin = .bundled
            copy.validationStatus = .unvalidated
            return copy
        }
    }

    /// Imported template metadata from `WFKManager`. Legacy descriptors written
    /// before checksums existed get their checksum and size backfilled from the
    /// real file so the resolver can validate them.
    private func importedDescriptorsWithBackfill() async -> [WFKNativeTemplateDescriptor] {
        let manager = WFKManager.shared
        let imported = manager.nativeTemplates
        guard !imported.isEmpty else { return [] }
        let nativeDirectory = manager.storage.nativeDirectory
        var result: [WFKNativeTemplateDescriptor] = []
        for var descriptor in imported {
            let needsBackfill = !descriptor.hasValidChecksum || descriptor.fileSizeBytes <= 0
            if needsBackfill,
               WFKPackageValidator.isSafeFileName(descriptor.fileName),
               let fingerprint = try? await inspector.fingerprint(at: nativeDirectory.appendingPathComponent(descriptor.fileName)) {
                descriptor = descriptor.with(checksum: fingerprint.sha256, fileSizeBytes: fingerprint.sizeBytes)
                descriptor.validatedAt = now()
                if let persisted = await persistBackfill(descriptor) {
                    descriptor = persisted
                }
            }
            result.append(descriptor)
        }
        return result
    }

    private func persistBackfill(_ descriptor: WFKNativeTemplateDescriptor) async -> WFKNativeTemplateDescriptor? {
        isApplyingBackfill = true
        defer { isApplyingBackfill = false }
        do {
            try await WFKManager.shared.registerNativeTemplate(descriptor)
            return descriptor
        } catch {
            return nil
        }
    }

    private func resolve(
        presetID: String,
        device: WFKDeviceProfile?,
        using snapshot: Snapshot
    ) -> WFKNativeTemplateResolution {
        WFKNativeTemplateResolver.resolve(
            presetID: presetID,
            device: device,
            descriptors: snapshot.descriptors,
            inspections: snapshot.inspections,
            fileURLs: snapshot.fileURLs,
            remoteDownloadAllowed: distribution.isConfigured,
            now: now()
        )
    }
}
