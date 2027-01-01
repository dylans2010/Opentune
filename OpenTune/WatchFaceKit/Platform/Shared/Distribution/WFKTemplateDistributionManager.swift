import Foundation
import WatchFaceKitCore
import Combine

/// Coordinates the template manifest, local template cache and downloads for
/// the UI. Remote access is read-only and uses the publishable key from the
/// app's Info.plist. When distribution is not configured (or the device is
/// offline) cached, bundled and imported templates keep working.
@MainActor
public final class WFKTemplateDistributionManager: ObservableObject {
    public static let shared = WFKTemplateDistributionManager()

    @Published public private(set) var manifestTemplates: [WFKNativeTemplateDescriptor] = []
    @Published public private(set) var cachedTemplates: [WFKNativeTemplateDescriptor] = []
    @Published public private(set) var isRefreshingManifest = false
    @Published public private(set) var activeDownloadID: String?
    @Published public private(set) var downloadProgress: Double?
    @Published public private(set) var lastError: String?

    public let configuration: WFKTemplateDistributionConfiguration
    public let manifestManager: WFKTemplateManifestManager
    public let cacheManager: WFKTemplateCacheManager
    public let downloadManager: WFKTemplateDownloadManager

    private var downloadTasks: [String: Task<WFKNativeTemplateDescriptor, Error>] = [:]

    public init(configuration: WFKTemplateDistributionConfiguration = .live()) {
        self.configuration = configuration
        let cacheManager = WFKTemplateCacheManager()
        let manifestManager = WFKTemplateManifestManager(configuration: configuration)
        self.cacheManager = cacheManager
        self.manifestManager = manifestManager
        self.downloadManager = WFKTemplateDownloadManager(configuration: configuration, cacheManager: cacheManager)
    }

    public var isConfigured: Bool { configuration.isConfigured }

    // MARK: Cached templates

    /// Reloads cached descriptor metadata from disk (fast, no network).
    @discardableResult
    public func refreshCachedTemplates() async -> [WFKNativeTemplateDescriptor] {
        let cached = await cacheManager.cachedDescriptors()
        cachedTemplates = cached
        return cached
    }

    // MARK: Remote manifest

    /// Refreshes the trusted remote catalog. A network failure keeps the last
    /// manifest and cached templates so offline preparation still works.
    @discardableResult
    public func refreshManifest(forceRefresh: Bool = false) async -> [WFKNativeTemplateDescriptor] {
        guard configuration.isConfigured else {
            manifestTemplates = []
            return []
        }
        if isRefreshingManifest { return manifestTemplates }
        isRefreshingManifest = true
        defer { isRefreshingManifest = false }
        do {
            let manifest = try await manifestManager.fetchManifest(forceRefresh: forceRefresh)
            let offered = manifest.templates.filter { $0.releaseStatus.isOffered }
            manifestTemplates = offered
            lastError = nil
            return offered
        } catch is CancellationError {
            return manifestTemplates
        } catch {
            let failure = WFKNativeInstallationFailure.from(error)
            lastError = failure.message
            return manifestTemplates
        }
    }

    // MARK: Downloads

    /// Downloads and caches one remote template. Concurrent calls for the same
    /// template and version share one task. Progress is published on the main
    /// actor.
    public func downloadTemplate(_ descriptor: WFKNativeTemplateDescriptor) async throws -> WFKNativeTemplateDescriptor {
        let key = "\(descriptor.id)|v\(descriptor.resourceVersion)"
        let task: Task<WFKNativeTemplateDescriptor, Error>
        if let existing = downloadTasks[key] {
            task = existing
        } else {
            activeDownloadID = key
            downloadProgress = 0
            let manager = downloadManager
            task = Task { [weak self] in
                try await manager.download(descriptor: descriptor) { [weak self] progress in
                    Task { @MainActor in
                        guard let self, self.activeDownloadID == key else { return }
                        self.downloadProgress = progress
                    }
                }
            }
            downloadTasks[key] = task
        }

        do {
            let stored = try await task.value
            finishDownload(key: key)
            cachedTemplates = await cacheManager.cachedDescriptors()
            return stored
        } catch {
            finishDownload(key: key)
            if !(error is CancellationError) {
                if let urlError = error as? URLError, urlError.code == .cancelled {
                    // Cancellation is not a user-facing error.
                } else {
                    lastError = WFKNativeInstallationFailure.from(error).message
                }
            }
            throw error
        }
    }

    /// Cancels every running download (used when the cache is cleared).
    public func cancelAllDownloads() async {
        for task in downloadTasks.values { task.cancel() }
        downloadTasks.removeAll()
        activeDownloadID = nil
        downloadProgress = nil
        await downloadManager.cancelAll()
    }

    /// Removes downloaded templates, the manifest cache and any in-flight
    /// downloads. Bundled, imported and saved designs are untouched.
    public func clearTemplateCache() async {
        await cancelAllDownloads()
        await cacheManager.clear()
        await manifestManager.clearCache()
        cachedTemplates = []
        manifestTemplates = []
        lastError = nil
    }

    public func cacheUsage() async -> Int64 {
        await cacheManager.usageBytes()
    }

    // MARK: Private

    private func finishDownload(key: String) {
        downloadTasks[key] = nil
        if activeDownloadID == key {
            activeDownloadID = nil
            downloadProgress = nil
        }
    }
}
