import Combine
import CoreImage
import Foundation
import ImageIO
import OpenTuneCore
import SwiftUI
import UIKit

extension Notification.Name {
    static let openTuneMemoryPressure = Notification.Name("com.opentune.memoryPressure")
}

actor ArtworkCache {
    static let shared = ArtworkCache()

    private struct PaletteRGB: Codable, Sendable {
        var r: Double
        var g: Double
        var b: Double
    }

    nonisolated(unsafe) private let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = CachePolicy.artwork.maxMemoryEntries
        cache.totalCostLimit = Int(CachePolicy.artwork.maxMemoryBytes)
        return cache
    }()

    nonisolated(unsafe) private let paletteMemory: NSCache<NSString, UIColor> = {
        let cache = NSCache<NSString, UIColor>()
        cache.countLimit = 256
        return cache
    }()

    let directory: URL
    private let palettesFileURL: URL
    private let pinnedFileURL: URL
    private var persistedPalettes: [String: PaletteRGB] = [:]
    private var pinnedKeys: Set<String> = []
    private var pinnedSaveTask: Task<Void, Never>?
    private var latestLibraryArtworkPinRevision: Int?
    private var inFlightImages: [String: Task<UIImage?, Never>] = [:]
    private var inFlightRaw: [String: Task<Data?, Never>] = [:]
    private var paletteSaveTask: Task<Void, Never>?
    private var memoryBytesEstimate: Int64 = 0
    private var memoryCountEstimate = 0
    private var hits: Int64 = 0
    private var misses: Int64 = 0
    private var evictions: Int64 = 0
    private var writesSincePrune = 0
    private var diskBudgetBytes = CachePolicy.artwork.maxDiskBytes
    private var diskEntryBudget = CachePolicy.artwork.maxDiskEntries

    nonisolated static let sharedCIContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false,
    ])

    init(directory: URL? = nil) {
        let resolved = directory ?? OpenTuneCacheLocations.directory(for: .artwork)
        try? FileManager.default.createDirectory(at: resolved, withIntermediateDirectories: true)
        self.directory = resolved
        self.palettesFileURL = resolved.appendingPathComponent("palettes.json")
        self.pinnedFileURL = resolved.appendingPathComponent("pinned-library-artwork.json")
        if let data = try? Data(contentsOf: pinnedFileURL),
           let keys = try? JSONDecoder().decode([String].self, from: data) {
            self.pinnedKeys = Set(keys)
        }
        if let data = try? Data(contentsOf: palettesFileURL),
           let decoded = try? JSONDecoder().decode([String: PaletteRGB].self, from: data) {
            self.persistedPalettes = decoded
            for (key, rgb) in decoded {
                paletteMemory.setObject(UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1), forKey: key as NSString)
            }
        }
    }

    nonisolated static func cacheKey(for url: URL, maxPixelSize: Int?) -> String {
        let bucket = Art.bucket(for: maxPixelSize ?? ArtworkURL.declaredMaxPixels(in: url.absoluteString))
        return "\(url.absoluteString)#\(bucket)"
    }

    nonisolated func cachedImage(for url: URL, maxPixelSize: Int? = nil) -> UIImage? {
        let key = Self.cacheKey(for: url, maxPixelSize: maxPixelSize) as NSString
        return memory.object(forKey: key)
    }

    nonisolated func cachedPaletteUIColor(for key: String) -> UIColor? {
        paletteMemory.object(forKey: key as NSString)
    }

    func storePaletteUIColor(_ color: UIColor, for key: String) {
        paletteMemory.setObject(color, forKey: key as NSString)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
        if persistedPalettes.count >= 500 {
            if let firstKey = persistedPalettes.keys.first {
                persistedPalettes.removeValue(forKey: firstKey)
            }
        }
        persistedPalettes[key] = PaletteRGB(r: Double(r), g: Double(g), b: Double(b))
        schedulePaletteSave()
    }

    func image(
        for url: URL,
        maxPixelSize: Int? = nil,
        priority: BackgroundWorkPriority = .visibleContent
    ) async -> UIImage? {
        let bucket = Art.bucket(for: maxPixelSize ?? ArtworkURL.declaredMaxPixels(in: url.absoluteString))
        let key = Self.cacheKey(for: url, maxPixelSize: bucket)
        if let hit = memory.object(forKey: key as NSString) {
            hits += 1
            return hit
        }
        if let existing = inFlightImages[key] {
            return await existing.value
        }

        let diskURL = self.diskFileURL(forKey: key)
        let task = Task<UIImage?, Never> {
            if let diskData = try? Data(contentsOf: diskURL),
               let decoded = await Task.detached(priority: .utility, operation: {
                   Self.downsampled(data: diskData, url: url, maxPixelSize: bucket)
               }).value {
                return decoded
            }

            guard let fetchedData = await self.rawImageData(for: url, diskURL: diskURL, priority: priority) else {
                return nil
            }
            return await Task.detached(priority: .utility) {
                Self.downsampled(data: fetchedData, url: url, maxPixelSize: bucket)
            }.value
        }

        inFlightImages[key] = task
        let resolved = await task.value
        inFlightImages.removeValue(forKey: key)

        if let resolved {
            let cost = max(1, Int(resolved.size.width * resolved.size.height * resolved.scale * resolved.scale * 4))
            memory.setObject(resolved, forKey: key as NSString, cost: cost)
            memoryCountEstimate = min(CachePolicy.artwork.maxMemoryEntries, memoryCountEstimate + 1)
            memoryBytesEstimate = min(CachePolicy.artwork.maxMemoryBytes, memoryBytesEstimate + Int64(cost))
            hits += 1
        } else {
            misses += 1
        }
        return resolved
    }

    /// Analysis must never turn a cache miss into a network request.
    func cachedArtwork(for thumbnail: String) -> UIImage? {
        for size in [Art.card, Art.row, Art.header, Art.player] {
            guard let url = Optional(thumbnail).artworkAt(size) else { continue }
            if let hit = cachedImage(for: url, maxPixelSize: size) { return hit }
            let key = Self.cacheKey(for: url, maxPixelSize: size)
            let file = url.isFileURL ? url : diskFileURL(forKey: key)
            if let data = try? Data(contentsOf: file, options: .mappedIfSafe),
               let image = Self.downsampled(data: data, url: url, maxPixelSize: Art.row) {
                return image
            }
        }
        return nil
    }

    func rawData(for url: URL, maxPixelSize: Int? = nil) async -> Data? {
        let bucket = Art.bucket(for: maxPixelSize ?? ArtworkURL.declaredMaxPixels(in: url.absoluteString))
        let key = Self.cacheKey(for: url, maxPixelSize: bucket)
        let diskURL = diskFileURL(forKey: key)
        if let diskData = try? Data(contentsOf: diskURL), !diskData.isEmpty {
            hits += 1
            return diskData
        }
        return await rawImageData(for: url, diskURL: diskURL, priority: .backgroundRefresh)
    }

    private func rawImageData(for url: URL, diskURL: URL, priority: BackgroundWorkPriority) async -> Data? {
        let rawKey = url.absoluteString
        if let running = inFlightRaw[rawKey] {
            return await running.value
        }
        let task = Task<Data?, Never> {
            await BackgroundWorkCoordinator.shared.run(lane: .artwork, priority: priority) {
                if url.isFileURL {
                    return try? Data(contentsOf: url)
                }
                if let recovered = LSSongworkElement.shared.cachedData(forArtworkKey: url.absoluteString) {
                    try? recovered.write(to: diskURL, options: .atomic)
                    return recovered
                }
                do {
                    let (data, response) = try await OpenTuneNetwork.artworkSession.data(from: url)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        return nil
                    }
                    guard !data.isEmpty else { return nil }
                    try? data.write(to: diskURL, options: .atomic)
                    return data
                } catch {
                    return nil
                }
            }
        }
        inFlightRaw[rawKey] = task
        let data = await task.value
        inFlightRaw.removeValue(forKey: rawKey)
        if data != nil {
            writesSincePrune += 1
            if writesSincePrune >= 24 {
                writesSincePrune = 0
                pruneDiskIfNeeded()
            }
        }
        return data
    }

    func prefetch(urlStrings: [String], pixelSize: Int, limit: Int = 16) async {
        guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
        for raw in urlStrings.prefix(max(0, limit)) {
            if Task.isCancelled { return }
            guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
            guard let url = Optional(raw).artworkAt(pixelSize) else { continue }
            if cachedImage(for: url, maxPixelSize: pixelSize) != nil { continue }
            _ = await image(for: url, maxPixelSize: pixelSize, priority: .backgroundRefresh)
        }
    }

    /// Pins every song cover, playlist cover, custom playlist cover and saved
    /// artist picture to the disk cache at the sizes the library screens use.
    /// Work runs in small paced batches and stops at once when the CPU
    /// safeguard or background policy asks for quiet.
    func pinLibraryArtwork(
        urlStrings: [String],
        pixelSizes: [Int],
        revision: Int,
        cardURLStrings: [String] = []
    ) async {
        if let latestLibraryArtworkPinRevision, revision < latestLibraryArtworkPinRevision { return }
        latestLibraryArtworkPinRevision = revision
        var work: [(url: URL, size: Int, hash: String)] = []
        var seen = Set<String>()
        func append(_ raw: String, _ size: Int) {
            guard !raw.isEmpty, let url = Optional(raw).artworkAt(size) else { return }
            let key = Self.cacheKey(for: url, maxPixelSize: size)
            let hash = "\(CacheStorage.fnv1a(key))"
            guard seen.insert(hash).inserted else { return }
            work.append((url, size, hash))
        }
        for raw in urlStrings {
            for size in pixelSizes { append(raw, size) }
        }
        // Playlist covers and saved artist pictures use the card size.
        for raw in cardURLStrings { append(raw, Art.card) }
        let currentPins = Set(work.map(\.hash))
        if pinnedKeys != currentPins {
            pinnedKeys = currentPins
            schedulePinnedSave()
            pruneDiskIfNeeded()
        }
        guard !work.isEmpty else { return }
        guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
        let batchSize = 4
        for start in stride(from: 0, to: work.count, by: batchSize) {
            if Task.isCancelled { return }
            guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
            let batch = Array(work[start..<min(start + batchSize, work.count)])
            await withTaskGroup(of: Void.self) { group in
                for item in batch {
                    group.addTask { [self] in
                        _ = await self.rawData(for: item.url, maxPixelSize: item.size)
                    }
                }
            }
            // Pace disk and network work so the UI thread stays fully free.
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    private func schedulePinnedSave() {
        pinnedSaveTask?.cancel()
        pinnedSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            await self.writePinnedNow()
        }
    }

    private func writePinnedNow() {
        guard let data = try? JSONEncoder().encode(Array(pinnedKeys).sorted()) else { return }
        try? data.write(to: pinnedFileURL, options: .atomic)
    }

    func applyBudget(memoryBytes: Int64, diskBytes: Int64) {
        let policy = CachePolicy.artwork
        let memoryLimit = Int(max(4 * 1024 * 1024, min(memoryBytes, policy.maxMemoryBytes)))
        if memory.totalCostLimit != memoryLimit {
            memory.totalCostLimit = memoryLimit
            memoryBytesEstimate = min(memoryBytesEstimate, Int64(memoryLimit))
        }
        let disk = max(8 * 1024 * 1024, diskBytes)
        let shrinking = disk < diskBudgetBytes
        diskBudgetBytes = disk
        diskEntryBudget = max(120, Int(Double(policy.maxDiskEntries) * Double(disk) / Double(policy.maxDiskBytes)))
        if shrinking { pruneDiskIfNeeded() }
    }

    func purgeMemory() {
        evictions += Int64(memoryCountEstimate)
        memory.removeAllObjects()
        memoryCountEstimate = 0
        memoryBytesEstimate = 0
        for task in inFlightImages.values { task.cancel() }
        for task in inFlightRaw.values { task.cancel() }
        inFlightImages.removeAll()
        inFlightRaw.removeAll()
    }

    func clearAll() {
        purgeMemory()
        paletteMemory.removeAllObjects()
        persistedPalettes.removeAll()
        pinnedSaveTask?.cancel()
        pinnedSaveTask = nil
        pinnedKeys.removeAll()
        try? FileManager.default.removeItem(at: pinnedFileURL)
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { return }
        for file in urls {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func pruneDiskIfNeeded() {
        let policy = CachePolicy.artwork
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: .skipsHiddenFiles
        ) else { return }

        var entries: [(url: URL, date: Date, size: Int64)] = []
        var totalBytes: Int64 = 0
        let staleCutoff = Date().addingTimeInterval(-policy.staleTTL)

        for url in urls where url.lastPathComponent != "palettes.json" && url.lastPathComponent != pinnedFileURL.lastPathComponent {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let mtime = values?.contentModificationDate ?? .distantPast
            if pinnedKeys.contains(String(url.deletingPathExtension().lastPathComponent)) { continue }
            let size = Int64(values?.fileSize ?? 0)
            if mtime < staleCutoff {
                try? FileManager.default.removeItem(at: url)
                evictions += 1
                continue
            }
            totalBytes += size
            entries.append((url, mtime, size))
        }

        guard entries.count > diskEntryBudget || totalBytes > diskBudgetBytes else { return }
        entries.sort { $0.date < $1.date }
        var count = entries.count
        var bytes = totalBytes
        for item in entries {
            guard count > diskEntryBudget || bytes > diskBudgetBytes else { break }
            if (try? FileManager.default.removeItem(at: item.url)) != nil {
                count -= 1
                bytes = max(0, bytes - item.size)
                evictions += 1
            }
        }
    }

    func metrics() -> CacheCategoryMetrics {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: .skipsHiddenFiles
        )) ?? []
        let diskBytes = urls.reduce(Int64(0)) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return CacheCategoryMetrics(
            category: .artwork,
            memoryEntries: memoryCountEstimate,
            memoryBytes: memoryBytesEstimate,
            diskEntries: urls.count,
            diskBytes: diskBytes,
            hits: hits,
            misses: misses,
            evictions: evictions
        )
    }

    private func diskFileURL(forKey key: String) -> URL {
        directory.appendingPathComponent("\(CacheStorage.fnv1a(key)).img")
    }

    private func schedulePaletteSave() {
        paletteSaveTask?.cancel()
        paletteSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            await self.writePalettesNow()
        }
    }

    private func writePalettesNow() {
        guard let data = try? JSONEncoder().encode(persistedPalettes) else { return }
        try? data.write(to: palettesFileURL, options: .atomic)
    }

    nonisolated static func downsampled(data: Data, url: URL, maxPixelSize: Int? = nil) -> UIImage? {
        let declared = ArtworkURL.declaredMaxPixels(in: url.absoluteString)
        let maxPixels = [declared, maxPixelSize].compactMap { $0 }.min() ?? Art.card
        guard maxPixels > 0,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: thumbnail)
    }
}

actor CacheWarmupCoordinator {
    static let shared = CacheWarmupCoordinator()
    private var warmupTask: Task<Void, Never>?

    func scheduleWarmup(
        currentSong: Song?,
        upcomingSongs: [Song],
        recentSongs: [Song],
        playlists: [LocalPlaylist],
        savedCollections: [SavedCollection],
        savedArtists: [SavedArtist],
        librarySongs: [Song],
        libraryRevision: Int
    ) {
        warmupTask?.cancel()
        warmupTask = Task(priority: .utility) {
            // Wait until the first frame and navigation settle before warmup.
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }

            // Prepare the provider visitor session early so the first stream
            // and search request does not pay for it.
            await Innertube.shared.prepare()
            guard !Task.isCancelled else { return }
            guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }

            if let currentURL = currentSong?.thumbnailUrl {
                await ArtworkCache.shared.prefetch(urlStrings: [currentURL], pixelSize: Art.player)
                await ArtworkCache.shared.prefetch(urlStrings: [currentURL], pixelSize: Art.row)
            }
            guard !Task.isCancelled else { return }

            let upcomingURLs = upcomingSongs.prefix(4).compactMap(\.thumbnailUrl)
            if !upcomingURLs.isEmpty {
                await ArtworkCache.shared.prefetch(urlStrings: upcomingURLs, pixelSize: Art.row)
            }
            guard !Task.isCancelled else { return }

            let playlistCardURLs = playlists.flatMap { playlist -> [String] in
                if let custom = Library.customArtworkURL(for: playlist) { return [custom.absoluteString] }
                return Array(playlist.covers.prefix(4))
            }
            let libraryCardURLs = Array(
                (playlistCardURLs
                    + savedArtists.compactMap(\.thumbnailUrl)
                    + savedCollections.compactMap(\.thumbnailUrl))
                    .prefix(600)
            )
            let cardURLs = Array(
                (recentSongs.prefix(8).compactMap(\.thumbnailUrl)
                    + savedCollections.prefix(6).compactMap(\.thumbnailUrl)
                    + Array(playlistCardURLs.prefix(16))
                    + savedArtists.prefix(8).compactMap(\.thumbnailUrl))
                    .prefix(24)
            )
            if !cardURLs.isEmpty {
                await ArtworkCache.shared.prefetch(urlStrings: cardURLs, pixelSize: Art.card, limit: 24)
            }
            guard !Task.isCancelled else { return }

            if await MusicRepository.cachedHome(allowStale: false) == nil,
               await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() {
                _ = try? await MusicRepository.home()
            }

            for song in ([currentSong].compactMap { $0 } + Array(recentSongs.prefix(3))) {
                if Task.isCancelled { return }
                guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
                if !song.isLocalTrack, await LyricsCache.shared.get(videoId: song.videoId) == nil {
                    _ = try? await LyricsCache.shared.fetch(
                        videoId: song.videoId,
                        title: song.title,
                        artist: song.artist,
                        durationMs: song.durationMs
                    )
                }
                await LyricsTranslationManager.shared.requestTranslation(
                    for: song,
                    target: nil,
                    priority: song.videoId == currentSong?.videoId ? .nowPlaying : .recent
                )
            }
            guard !Task.isCancelled else { return }
            guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
            let libraryArtwork = Array(librarySongs.prefix(1500).compactMap(\.thumbnailUrl))
            if !libraryArtwork.isEmpty || !libraryCardURLs.isEmpty {
                await ArtworkCache.shared.pinLibraryArtwork(
                    urlStrings: libraryArtwork,
                    pixelSizes: [Art.row, Art.card],
                    revision: libraryRevision,
                    cardURLStrings: libraryCardURLs
                )
            }
        }
    }

    func scheduleTranslationPreparation(tiers: [(priority: LyricsTranslationPriority, songs: [Song])]) async {
        await LyricsTranslationManager.shared.prepareLibrary(tiers)
    }

    func cancel() {
        warmupTask?.cancel()
        warmupTask = nil
        LyricsTranslationManager.shared.cancelAllTranslations()
    }
}

@MainActor
final class GlobalCacheManager: ObservableObject {
    static let shared = GlobalCacheManager()

    @Published private(set) var metrics = CacheMetrics()
    @Published private(set) var isClearing = false
    @Published private(set) var memoryWarningCount = 0
    @Published private(set) var featureMetrics: [FeatureCacheMetrics] = []
    private var featureCaches: [any FeatureCacheParticipant] = []

    weak var playlistSuggestionStore: PlaylistSuggestionStore?
    private var pressureCooldownTask: Task<Void, Never>?
    private var libraryArtworkCancellable: AnyCancellable?
    private var libraryArtworkFingerprint = ""

    private init() {}

    func register(_ cache: any FeatureCacheParticipant) {
        guard !featureCaches.contains(where: { $0.cacheID == cache.cacheID }) else { return }
        featureCaches.append(cache)
    }

    func unregister(_ cache: any FeatureCacheParticipant) {
        featureCaches.removeAll { $0.cacheID == cache.cacheID }
        featureMetrics.removeAll { $0.id == cache.cacheID }
    }

    var featureDiskBytes: Int64 { featureMetrics.reduce(0) { $0 + $1.diskBytes } }

    func clearFeatureCache(id: String) async {
        isClearing = true
        defer { isClearing = false }
        for cache in featureCaches where cache.cacheID == id { await cache.clearCache() }
        _ = await refreshMetrics()
    }

    func releaseSpeculativeWork() async {
        await CacheWarmupCoordinator.shared.cancel()
        await BackgroundWorkCoordinator.shared.handleMemoryPressure(active: true)
        pressureCooldownTask?.cancel()
        pressureCooldownTask = Task {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            await BackgroundWorkCoordinator.shared.handleMemoryPressure(active: false)
        }
    }

    func releaseDecodedMedia() async {
        BlurredArtworkCache.shared.purgeMemory()
        ArtworkColorExtractor.shared.purgeMemory()
        await ArtworkCache.shared.purgeMemory()
        await MIEArtworkCacheManager.shared.purgeMemory()
    }

    func releaseDerivedData() async {
        RecordingMetadataVerifier.purgeCaches()
        FuzzyMatcher.purgeCache()
        LibraryDuplicates.purgeCache()
        LyricsTranslationManager.shared.purgeMemory()
        for cache in featureCaches { await cache.purgeCacheMemory() }
        await CatalogCache.shared.purgeMemory()
        await DiscoveryCache.shared.purgeMemory()
        await IntelligenceCache.shared.purgeMemory()
        await LyricsCache.shared.purgeMemory()
        await SearchCache.shared.purgeMemory()
        await PlaylistCache.shared.purgeMemory()
    }

    func releaseInactiveResources() {
        memoryWarningCount += 1
        OpenTuneLog.cache.notice("Memory pressure #\(self.memoryWarningCount, privacy: .public) — releasing inactive resources")
        NotificationCenter.default.post(name: .openTuneMemoryPressure, object: nil)
    }

    func applyBudgets(_ budgets: CacheBudgets) {
        Task(priority: .utility) {
            await ArtworkCache.shared.applyBudget(memoryBytes: budgets.artworkMemoryBytes, diskBytes: budgets.artworkDiskBytes)
        }
    }

    func scheduleStartupWarmup(library: Library, player: Player) {
        observeLibraryArtworkChanges(library)
        let current = player.current
        let upcoming = Array(player.upNext.prefix(4))
        let recent = Array(library.recent.prefix(10))
        let playlists = Array(library.playlists)
        let savedCollections = Array(library.saved.prefix(200))
        let savedArtists = Array(library.savedArtists)
        Task(priority: .utility) {
            await CacheWarmupCoordinator.shared.scheduleWarmup(
                currentSong: current,
                upcomingSongs: upcoming,
                recentSongs: recent,
                playlists: playlists,
                savedCollections: savedCollections,
                savedArtists: savedArtists,
                librarySongs: library.allLibrarySongs,
                libraryRevision: library.revision
            )
        }
        scheduleTranslationPreparation(library: library, player: player)
    }

    private func observeLibraryArtworkChanges(_ library: Library) {
        guard libraryArtworkCancellable == nil else { return }
        libraryArtworkFingerprint = Self.libraryArtworkFingerprint(
            songs: library.allLibrarySongs,
            playlists: library.playlists,
            savedArtists: library.savedArtists
        )
        libraryArtworkCancellable = Publishers.CombineLatest3(
            library.$allLibrarySongs,
            library.$playlists,
            library.$savedArtists
        )
        .debounce(for: .seconds(3), scheduler: RunLoop.main)
        .sink { [weak self] songs, playlists, savedArtists in
            guard let self else { return }
            let fingerprint = Self.libraryArtworkFingerprint(songs: songs, playlists: playlists, savedArtists: savedArtists)
            guard fingerprint != self.libraryArtworkFingerprint else { return }
            self.libraryArtworkFingerprint = fingerprint
            let revision = library.revision
            Task(priority: .utility) {
                let playlistCards = playlists.flatMap { playlist -> [String] in
                    if let custom = Library.customArtworkURL(for: playlist) { return [custom.absoluteString] }
                    return Array(playlist.covers.prefix(4))
                }
                let cardURLs = Array((playlistCards + savedArtists.compactMap(\.thumbnailUrl)).prefix(600))
                await ArtworkCache.shared.pinLibraryArtwork(
                    urlStrings: Array(songs.prefix(1500).compactMap(\.thumbnailUrl)),
                    pixelSizes: [Art.row, Art.card],
                    revision: revision,
                    cardURLStrings: cardURLs
                )
            }
        }
    }

    private static func libraryArtworkFingerprint(
        songs: [Song],
        playlists: [LocalPlaylist],
        savedArtists: [SavedArtist]
    ) -> String {
        let songPart = songs.map { "\($0.videoId):\($0.thumbnailUrl ?? "")" }.joined(separator: "|")
        let playlistPart = playlists.map { "\($0.id):\($0.covers.joined(separator: ",")):\($0.customArtworkPath ?? "")" }.joined(separator: "|")
        let artistPart = savedArtists.map { "\($0.browseId):\($0.thumbnailUrl ?? "")" }.joined(separator: "|")
        return CacheStorage.fnv1a("\(songPart)#\(playlistPart)#\(artistPart)")
    }

    static func translationTiers(
        library: Library,
        player: Player? = nil,
        includeAllLibrarySongs: Bool = false
    ) -> [(priority: LyricsTranslationPriority, songs: [Song])] {
        let byId: [String: Song] = Dictionary(
            library.allLibrarySongs.map { ($0.videoId, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let frequent = library.playCounts
            .sorted { $0.value > $1.value }
            .prefix(25)
            .compactMap { byId[$0.key] }
        let recentPlayed = Array(library.history.prefix(50).map(\.song))
        let downloaded = Array(library.downloads.prefix(100).map(\.song))
        let recentlyAdded = Array(library.allLibrarySongs
            .sorted { (library.addedDates[$0.videoId] ?? .distantPast) > (library.addedDates[$1.videoId] ?? .distantPast) }
            .prefix(50))
        let rest = includeAllLibrarySongs
            ? library.allLibrarySongs
            : Array(library.allLibrarySongs.prefix(500))
        return [
            (.nowPlaying, player?.current.map { [$0] } ?? []),
            (.upcoming, Array(player?.upNext ?? [])),
            (.frequent, frequent),
            (.liked, library.liked),
            (.recent, recentPlayed),
            (.downloaded, downloaded),
            (.recentlyAdded, recentlyAdded),
            (.other, rest),
        ]
    }

    private func scheduleTranslationPreparation(library: Library, player: Player) {
        let tiers = Self.translationTiers(library: library, player: player, includeAllLibrarySongs: false)
        Task(priority: .utility) {
            await CacheWarmupCoordinator.shared.scheduleTranslationPreparation(tiers: tiers)
        }
    }

    @discardableResult
    func refreshMetrics() async -> CacheMetrics {
        async let art = ArtworkCache.shared.metrics()
        async let cat = CatalogCache.shared.metrics()
        async let disc = DiscoveryCache.shared.metrics()
        async let intel = IntelligenceCache.shared.metrics()
        async let lyr = LyricsCache.shared.metrics()
        async let tr = LyricsTranslationManager.shared.metrics()
        async let srch = SearchCache.shared.metrics()
        async let plBase = PlaylistCache.shared.metrics()

        var playlistMetrics = await plBase
        if let store = playlistSuggestionStore {
            playlistMetrics.diskBytes += store.diskUsageBytes()
            playlistMetrics.diskEntries += (store.entries.isEmpty ? 0 : 1)
            playlistMetrics.memoryEntries += store.entries.count
        }

        let built = CacheMetrics(
            categories: [
                await art,
                await cat,
                await disc,
                await intel,
                await lyr,
                await tr,
                await srch,
                playlistMetrics,
            ],
            generatedAt: Date()
        )
        var features: [FeatureCacheMetrics] = []
        for cache in featureCaches { features.append(await cache.cacheMetrics()) }
        features.removeAll { metric in !featureCaches.contains { $0.cacheID == metric.id } }
        if featureMetrics != features { featureMetrics = features }
        metrics = built
        return built
    }

    func clear(_ category: CacheCategory) async {
        isClearing = true
        defer { isClearing = false }
        switch category {
        case .artwork:
            BlurredArtworkCache.shared.purgeMemory()
            ArtworkColorExtractor.shared.purgeMemory()
            await ArtworkCache.shared.clearAll()
            await MIEArtworkCacheManager.shared.clearAll()
        case .catalog:
            await CatalogCache.shared.clearAll()
        case .discovery:
            await DiscoveryCache.shared.clearAll()
        case .intelligence:
            await IntelligenceCache.shared.clearAll()
        case .lyrics:
            await LyricsCache.shared.clear()
        case .translation:
            await LyricsTranslationManager.shared.clearCache()
        case .search:
            await SearchCache.shared.clearAll()
        case .playlist:
            await PlaylistCache.shared.clearAll()
            playlistSuggestionStore?.clearCache()
        }
        _ = await refreshMetrics()
    }

    func clearAllDisposableCaches() async {
        isClearing = true
        defer { isClearing = false }
        await CacheWarmupCoordinator.shared.cancel()
        BlurredArtworkCache.shared.purgeMemory()
        ArtworkColorExtractor.shared.purgeMemory()
        RecordingMetadataVerifier.purgeCaches()
        FuzzyMatcher.purgeCache()
        LibraryDuplicates.purgeCache()
        await ArtworkCache.shared.clearAll()
        await MIEArtworkCacheManager.shared.clearAll()
        await CatalogCache.shared.clearAll()
        await DiscoveryCache.shared.clearAll()
        await IntelligenceCache.shared.clearAll()
        await LyricsCache.shared.clear()
        await LyricsTranslationManager.shared.clearCache()
        await SearchCache.shared.clearAll()
        await PlaylistCache.shared.clearAll()
        playlistSuggestionStore?.clearCache()
        await HapticTimelineStore.shared.clear()
        await ISRCResolver.shared.clear()
        for cache in featureCaches { await cache.clearCache() }
        URLCache.shared.removeAllCachedResponses()
        _ = await refreshMetrics()
    }

    func performMaintenance() async {
        let participants = featureCaches
        await BackgroundWorkCoordinator.shared.run(lane: .maintenance, priority: .maintenance) {
            for cache in participants { await cache.pruneCache() }
            await ArtworkCache.shared.pruneDiskIfNeeded()
            await MIEArtworkCacheManager.shared.trimToBudgetIfNeeded()
            await CatalogCache.shared.pruneDisk()
            await DiscoveryCache.shared.pruneDisk()
            await IntelligenceCache.shared.pruneDisk()
            await LyricsCache.shared.pruneDiskIfNeeded()
            await SearchCache.shared.pruneDisk()
            await PlaylistCache.shared.pruneDisk()
        }
    }
}
