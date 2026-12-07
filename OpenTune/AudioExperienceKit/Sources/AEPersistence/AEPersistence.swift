import Foundation
import AEFoundation

/// The on-disk layout owned by Audio Experience.
///
/// Authoritative user assets (containers, custom spatial metadata, mix presets) are kept in
/// protected directories; analysis, profiles, waveforms, stems and range caches are disposable.
public struct AEPersistenceDirectories: Sendable, Hashable {
    public let root: URL
    public let catalog: URL
    public let analysis: URL
    public let profiles: URL
    public let containers: URL
    public let stems: URL
    public let spatialMetadata: URL
    public let transitionMetadata: URL
    public let waveforms: URL
    public let models: URL
    public let integrity: URL
    public let processingQueue: URL
    public let rangeCache: URL
    public let mixPresets: URL

    public init(root: URL) {
        self.root = root
        catalog = root.appendingPathComponent("Catalog", isDirectory: true)
        analysis = root.appendingPathComponent("Analysis", isDirectory: true)
        profiles = root.appendingPathComponent("OptimizationProfiles", isDirectory: true)
        containers = root.appendingPathComponent("Containers", isDirectory: true)
        stems = root.appendingPathComponent("Stems", isDirectory: true)
        spatialMetadata = root.appendingPathComponent("SpatialMetadata", isDirectory: true)
        transitionMetadata = root.appendingPathComponent("TransitionMetadata", isDirectory: true)
        waveforms = root.appendingPathComponent("Waveforms", isDirectory: true)
        models = root.appendingPathComponent("Models", isDirectory: true)
        integrity = root.appendingPathComponent("Integrity", isDirectory: true)
        processingQueue = root.appendingPathComponent("ProcessingQueue", isDirectory: true)
        rangeCache = root.appendingPathComponent("RangeCache", isDirectory: true)
        mixPresets = root.appendingPathComponent("MixPresets", isDirectory: true)
    }

    public var all: [URL] {
        [
            root, catalog, analysis, profiles, containers, stems, spatialMetadata,
            transitionMetadata, waveforms, models, integrity, processingQueue, rangeCache, mixPresets,
        ]
    }

    /// Paths that must never be evicted.
    public var protectedRoots: [URL] { [containers, spatialMetadata, mixPresets] }
}

/// Composes the catalog, content-addressed store and eviction policy into one facade.
public actor AEPersistenceStore {
    public let directories: AEPersistenceDirectories
    public let catalog: AECatalogStore
    public let blobs: ContentAddressedStore
    public let eviction: AEEvictableCacheQuotaManager
    public let syncExporter: DeviceSyncMetadataExporter

    public init(
        root: URL,
        quotaBytes: Int64 = 8 * 1024 * 1024 * 1024,
        freeSpaceFloorBytes: Int64 = 1_000_000_000
    ) throws(AEError) {
        let directories = AEPersistenceDirectories(root: root)
        let manager = FileManager.default
        for directory in directories.all {
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw .io("Unable to create the Audio Experience storage hierarchy.", url: directory)
            }
        }
        self.directories = directories

        catalog = try AECatalogStore(directory: directories.catalog)
        blobs = try ContentAddressedStore(root: directories.analysis)
        eviction = AEEvictableCacheQuotaManager(
            quotaBytes: quotaBytes,
            protectedGuard: AEProtectedAssetGuard(protectedRoots: directories.protectedRoots),
            freeSpaceFloorBytes: freeSpaceFloorBytes
        )
        syncExporter = DeviceSyncMetadataExporter()
    }

    public func close() async {
        await catalog.close()
    }

    // MARK: Storage accounting

    /// Real byte counts measured from the filesystem, separated by storage class.
    public func storageReport() async -> AEStorageReport
    {
        let catalogBytes = await catalog.databaseBytes()
        return AEStorageReport(
            analysisBytes: ContentAddressedStore.directorySize(directories.analysis),
            profileBytes: catalogBytes + ContentAddressedStore.directorySize(directories.profiles),
            waveformBytes: ContentAddressedStore.directorySize(directories.waveforms),
            stemBytes: ContentAddressedStore.directorySize(directories.stems),
            containerBytes: ContentAddressedStore.directorySize(directories.containers),
            modelBytes: ContentAddressedStore.directorySize(directories.models),
            rangeCacheBytes: ContentAddressedStore.directorySize(directories.rangeCache)
        )
    }

    /// Registers disposable caches with the eviction policy.
    ///
    /// Priorities: profiles are cheap to rebuild but expensive to compute (1), stems and waveforms
    /// are expensive (2), analysis (3), and byte-range cache is the most disposable (4).
    public func refreshEvictionRegistrations() async {
        await eviction.register(contentsOf: directories.profiles, priority: 1)
        await eviction.register(contentsOf: directories.stems, priority: 2)
        await eviction.register(contentsOf: directories.waveforms, priority: 2)
        await eviction.register(contentsOf: directories.analysis, priority: 3)
        await eviction.register(contentsOf: directories.rangeCache, priority: 4)
    }

    @discardableResult
    public func evictIfNeeded() async throws(AEError) -> [AEEvictionRecord] {
        await refreshEvictionRegistrations()
        return try await eviction.evictIfNeeded()
    }

    /// Removes disposable derived data only; protected containers, spatial metadata and mix presets
    /// are untouched by construction.
    @discardableResult
    public func clearDisposableAnalysisCache() async throws(AEError) -> Int {
        try await clear(directories: [directories.analysis, directories.waveforms])
    }

    @discardableResult
    public func clearEstimatedStemCache() async throws(AEError) -> Int {
        try await clear(directories: [directories.stems])
    }

    private func clear(directories targets: [URL]) async throws(AEError) -> Int {
        let manager = FileManager.default
        var removed = 0
        for directory in targets {
            guard !directories.protectedRoots.contains(directory) else { continue }
            let contents = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for url in contents {
                do {
                    try manager.removeItem(at: url)
                    removed += 1
                } catch {
                    throw .io("Unable to clear a disposable cache file.", url: url)
                }
            }
        }
        return removed
    }

    // MARK: Sync

    public func deviceSyncManifest(limit: Int = 10_000) async throws(AEError) -> AEDeviceSyncManifest {
        let records = try await catalog.allTracks(limit: limit)
        return syncExporter.manifest(from: records)
    }
}
