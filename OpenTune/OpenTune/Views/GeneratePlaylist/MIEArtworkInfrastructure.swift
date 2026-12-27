import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import OpenTuneCore
import UIKit

// MARK: - Configuration

struct MIEArtworkCacheConfiguration: Sendable {
    static let `default` = MIEArtworkCacheConfiguration(
        previewPixels: 64,
        tilePixels: 128,
        foregroundPixels: 256,
        diskBudgetBytes: 180 * 1024 * 1024,
        memoryCountLimit: 120,
        memoryCostLimit: 64 * 1024 * 1024,
        maxConcurrentDownloads: 2
    )

    var previewPixels: Int
    var tilePixels: Int
    var foregroundPixels: Int
    var diskBudgetBytes: Int64
    var memoryCountLimit: Int
    var memoryCostLimit: Int
    var maxConcurrentDownloads: Int
}

enum MIEArtworkVariant: Int, CaseIterable, Codable, Sendable, Hashable {
    case preview = 64
    case tile = 128
    case foreground = 256

    var pixels: Int {
        switch self {
        case .preview: return 64
        case .tile: return 128
        case .foreground: return 256
        }
    }

    /// Existing ArtworkCache buckets are sized for these requests. Mosaic tiles
    /// reuse the row bucket (160 px) and foreground variants reuse the card
    /// bucket (480 px) so no extra full-size downloads are introduced.
    var fetchPixels: Int {
        switch self {
        case .preview, .tile: return Art.row
        case .foreground: return Art.card
        }
    }
}

// MARK: - Color metadata

struct MIEArtworkColor: Codable, Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double

    var uiColor: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }
    var simd: SIMD4<Float> { SIMD4<Float>(Float(r), Float(g), Float(b), 1) }
}

enum MIEArtworkColorAnalyzer {
    /// Extracts a small palette from a square image: average, a light accent
    /// and a deep accent, using a cheap 8×8 downsample.
    static func colors(from image: UIImage) -> [MIEArtworkColor] {
        guard let cg = image.cgImage else { return [MIEArtworkColor(r: 0.35, g: 0.4, b: 0.55)] }
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return [MIEArtworkColor(r: 0.35, g: 0.4, b: 0.55)]
        }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        var sumR = 0.0, sumG = 0.0, sumB = 0.0
        var bright = MIEArtworkColor(r: 0.4, g: 0.45, b: 0.6)
        var brightScore = -1.0
        var deep = MIEArtworkColor(r: 0.15, g: 0.15, b: 0.25)
        var deepScore = Double.greatestFiniteMagnitude
        for index in 0..<(side * side) {
            let r = Double(pixels[index * 4]) / 255.0
            let g = Double(pixels[index * 4 + 1]) / 255.0
            let b = Double(pixels[index * 4 + 2]) / 255.0
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            sumR += r; sumG += g; sumB += b
            if luma > brightScore { brightScore = luma; bright = MIEArtworkColor(r: r, g: g, b: b) }
            if luma < deepScore { deepScore = luma; deep = MIEArtworkColor(r: r, g: g, b: b) }
        }
        let count = Double(side * side)
        let average = MIEArtworkColor(r: sumR / count, g: sumG / count, b: sumB / count)
        return [average, bright, deep]
    }
}

// MARK: - Bitmap

/// 128×128 RGBA8 bitmap ready to upload into the Metal atlas. Stored in
/// premultiplied RGBA with alpha 1 (artwork is opaque).
struct MIEArtworkBitmap: Sendable {
    static let side = 128
    let bytes: [UInt8]

    static func make(from image: UIImage, pixels: Int = MIEArtworkBitmap.side) -> MIEArtworkBitmap? {
        guard let cg = image.cgImage else { return nil }
        let side = pixels
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &bytes,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        // Aspect-fill square crop.
        let width = CGFloat(cg.width), height = CGFloat(cg.height)
        let scale = max(CGFloat(side) / max(width, 1), CGFloat(side) / max(height, 1))
        let drawWidth = width * scale, drawHeight = height * scale
        context.draw(cg, in: CGRect(
            x: (CGFloat(side) - drawWidth) * 0.5,
            y: (CGFloat(side) - drawHeight) * 0.5,
            width: drawWidth,
            height: drawHeight
        ))
        // Force opaque alpha for every pixel.
        for index in stride(from: 3, to: bytes.count, by: 4) { bytes[index] = 255 }
        return MIEArtworkBitmap(bytes: bytes)
    }
}

// MARK: - Image tools

enum MIEImageTools {
    static func squareImage(_ image: UIImage, pixels: Int) -> UIImage? {
        let size = CGSize(width: pixels, height: pixels)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            let sourceSize = image.size
            guard sourceSize.width > 0, sourceSize.height > 0 else { return }
            let scale = max(size.width / sourceSize.width, size.height / sourceSize.height)
            let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
            image.draw(in: CGRect(
                x: (size.width - drawSize.width) * 0.5,
                y: (size.height - drawSize.height) * 0.5,
                width: drawSize.width,
                height: drawSize.height
            ))
        }
    }

    static func jpegData(squareImage image: UIImage, pixels: Int, quality: CGFloat = 0.82) -> Data? {
        squareImage(image, pixels: pixels)?.jpegData(compressionQuality: quality)
    }

    static func decode(data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Key and candidate

enum MIEArtworkKey {
    /// Shared album art dedupes to one key. Falls back to album or song id when
    /// no thumbnail URL exists.
    static func key(for song: Song) -> String {
        if let thumbnail = song.thumbnailUrl, !thumbnail.isEmpty {
            if let url = Optional(thumbnail).artworkAt(Art.row) {
                return "url:\(url.absoluteString)"
            }
            return "url:\(thumbnail)"
        }
        if let albumId = song.albumId, !albumId.isEmpty { return "album:\(albumId)" }
        return "song:\(song.videoId)"
    }

    static func thumbnail(for song: Song) -> String? {
        guard let thumbnail = song.thumbnailUrl, !thumbnail.isEmpty else { return nil }
        return thumbnail
    }

    static func diskName(for key: String, variant: MIEArtworkVariant) -> String {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(digest)_\(variant.pixels).jpg"
    }
}

struct MIEArtworkCandidate: Hashable, Sendable, Identifiable {
    let key: String
    let thumbnailUrl: String?
    let songId: String
    let title: String
    let artist: String
    var id: String { key }
}

// MARK: - Persistent metadata index

struct MIEArtworkRecord: Codable, Sendable {
    enum State: String, Codable, Sendable {
        case indexed        // metadata known, no local files
        case downloading
        case ready          // at least one variant on disk
        case failed
    }

    var key: String
    var songIds: [String]
    var albumId: String?
    var provider: String
    var sourceURL: String?
    /// Variant pixel size (as a string key for stable JSON) → file name.
    var files: [String: String]
    var width: Int?
    var height: Int?
    var contentHash: String?
    var state: State
    var colors: [MIEArtworkColor]
    var lastAccess: Date
    var lastValidated: Date
    var lastFailure: Date?

    var isReady: Bool { state == .ready && !files.isEmpty }
}

actor MIEArtworkCacheIndex {
    static let shared = MIEArtworkCacheIndex()

    let directory: URL
    private let indexURL: URL
    private var records: [String: MIEArtworkRecord] = [:]
    private var loaded = false
    private var dirty = false

    init() {
        let root = OpenTuneCacheLocations.directory(for: .artwork).appendingPathComponent("MIEArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.directory = root
        self.indexURL = root.appendingPathComponent("index.json")
    }

    private func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let decoded = try? decoder.decode([String: MIEArtworkRecord].self, from: data) {
            records = decoded
        }
    }

    func saveIfNeeded() {
        ensureLoaded()
        guard dirty else { return }
        dirty = false
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(records) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    func record(for key: String) -> MIEArtworkRecord? {
        ensureLoaded()
        return records[key]
    }

    func allRecords() -> [MIEArtworkRecord] {
        ensureLoaded()
        return Array(records.values)
    }

    func keyCount() -> Int {
        ensureLoaded()
        return records.count
    }

    func cachedKeyCount() -> Int {
        ensureLoaded()
        return records.values.filter(\.isReady).count
    }

    /// Syncs the whole accessible library into the persistent metadata index.
    /// Returns the number of records whose metadata changed.
    @discardableResult
    func sync(songs: [Song]) -> Int {
        ensureLoaded()
        let now = Date()
        var changed = 0
        for song in songs {
            let key = MIEArtworkKey.key(for: song)
            let thumbnail = MIEArtworkKey.thumbnail(for: song)
            if var record = records[key] {
                var mutated = false
                if !record.songIds.contains(song.videoId) {
                    record.songIds.append(song.videoId)
                    if record.songIds.count > 64 { record.songIds.removeFirst(record.songIds.count - 64) }
                    mutated = true
                }
                if let thumbnail, record.sourceURL != thumbnail {
                    record.sourceURL = thumbnail
                    record.state = .indexed
                    record.lastFailure = nil
                    mutated = true
                }
                if let albumId = song.albumId, !albumId.isEmpty, record.albumId != albumId {
                    record.albumId = albumId
                    mutated = true
                }
                if mutated {
                    records[key] = record
                    changed += 1
                    dirty = true
                }
            } else {
                records[key] = MIEArtworkRecord(
                    key: key,
                    songIds: [song.videoId],
                    albumId: song.albumId,
                    provider: song.isLocalTrack ? "local" : "youtube",
                    sourceURL: thumbnail,
                    files: [:],
                    width: nil,
                    height: nil,
                    contentHash: nil,
                    state: thumbnail == nil ? .failed : .indexed,
                    colors: [],
                    lastAccess: now,
                    lastValidated: now,
                    lastFailure: nil
                )
                changed += 1
                dirty = true
            }
        }
        if changed > 0 { saveIfNeeded() }
        return changed
    }

    func pendingEntries(limit: Int) -> [MIEArtworkRecord] {
        ensureLoaded()
        let now = Date()
        let retryWindow: TimeInterval = 10 * 60
        return records.values
            .filter { record in
                guard record.sourceURL != nil else { return false }
                if record.state == .indexed { return true }
                if record.state == .failed, let failed = record.lastFailure {
                    return now.timeIntervalSince(failed) > retryWindow
                }
                return false
            }
            .sorted { $0.lastAccess > $1.lastAccess }
            .prefix(limit)
            .map { $0 }
    }

    func update(key: String, _ transform: (inout MIEArtworkRecord) -> Void) {
        ensureLoaded()
        var record = records[key] ?? MIEArtworkRecord(
            key: key, songIds: [], albumId: nil, provider: "youtube", sourceURL: nil,
            files: [:], width: nil, height: nil, contentHash: nil, state: .indexed,
            colors: [], lastAccess: Date(), lastValidated: Date(), lastFailure: nil
        )
        transform(&record)
        records[key] = record
        dirty = true
        saveIfNeeded()
    }

    func markAccess(key: String) {
        ensureLoaded()
        guard var record = records[key] else { return }
        record.lastAccess = Date()
        records[key] = record
        dirty = true
    }

    func removeFileRecord(key: String, variant: MIEArtworkVariant) {
        ensureLoaded()
        guard var record = records[key] else { return }
        record.files.removeValue(forKey: "\(variant.pixels)")
        if record.files.isEmpty { record.state = .indexed }
        records[key] = record
        dirty = true
    }

    func reset() {
        records = [:]
        dirty = true
        loaded = true
        saveIfNeeded()
    }

    func missingFiles(for key: String) -> [String] {
        ensureLoaded()
        guard let record = records[key] else { return [] }
        return record.files.values.filter { file in
            !FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path)
        }
    }

    /// Drops file references that no longer exist and marks the record indexed.
    func reconcileMissingFiles() -> Int {
        ensureLoaded()
        var repaired = 0
        for (key, var record) in records {
            let missing = record.files.filter { !FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.value).path) }
            if !missing.isEmpty {
                for variantKey in missing.keys { record.files.removeValue(forKey: variantKey) }
                if record.files.isEmpty { record.state = .indexed }
                record.lastValidated = Date()
                records[key] = record
                repaired += 1
            }
        }
        if repaired > 0 { dirty = true; saveIfNeeded() }
        return repaired
    }
}

// MARK: - Stats

struct MIEArtworkCacheStats: Sendable {
    var indexedCount: Int = 0
    var cachedCount: Int = 0
    var diskBytes: Int64 = 0
    var memoryCount: Int = 0
    var hits: Int = 0
    var misses: Int = 0
    var downloads: Int = 0
    var failures: Int = 0
    var activeDownloads: Int = 0

    var hitRate: Double {
        let total = hits + misses
        return total > 0 ? Double(hits) / Double(total) : 0
    }
}

// MARK: - Cache manager (tier A/B/C orchestration on top of ArtworkCache)

actor MIEArtworkCacheManager {
    static let shared = MIEArtworkCacheManager()

    let configuration = MIEArtworkCacheConfiguration.default
    let directory: URL
    private let index = MIEArtworkCacheIndex.shared
    private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var hits = 0
    private var misses = 0
    private var downloads = 0
    private var failures = 0
    private var preparedSessionCount = 0
    private var preparationTask: Task<Void, Never>?
    private var offlineMode = false

    init() {
        let root = OpenTuneCacheLocations.directory(for: .artwork).appendingPathComponent("MIEArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.directory = root
        memory.countLimit = configuration.memoryCountLimit
        memory.totalCostLimit = configuration.memoryCostLimit
    }

    func setOfflineMode(_ offline: Bool) {
        offlineMode = offline
    }

    func fileURL(key: String, variant: MIEArtworkVariant) -> URL {
        directory.appendingPathComponent(MIEArtworkKey.diskName(for: key, variant: variant))
    }

    /// Loads the best local variant (or fetches through the existing
    /// ArtworkCache) for a candidate. Persisted variants survive relaunches.
    func image(for candidate: MIEArtworkCandidate, variant: MIEArtworkVariant = .tile) async -> UIImage? {
        let memoryKey = "\(candidate.key)#\(variant.rawValue)" as NSString
        if let hit = memory.object(forKey: memoryKey) {
            hits += 1
            await index.markAccess(key: candidate.key)
            return hit
        }
        if let existing = inFlight[memoryKey as String] {
            return await existing.value
        }
        let task = Task<UIImage?, Never> { [directory] in
            // Tier C: persistent disk variant.
            let url = directory.appendingPathComponent(MIEArtworkKey.diskName(for: candidate.key, variant: variant))
            if let data = try? Data(contentsOf: url),
               let image = await Task.detached(priority: .utility, operation: { MIEImageTools.decode(data: data) }).value {
                return image
            }
            // Check a larger local variant before touching the network.
            if variant != .foreground {
                let larger = directory.appendingPathComponent(MIEArtworkKey.diskName(for: candidate.key, variant: .foreground))
                if let data = try? Data(contentsOf: larger),
                   let image = await Task.detached(priority: .utility, operation: { MIEImageTools.decode(data: data) }).value {
                    return image
                }
            }
            guard let thumbnail = candidate.thumbnailUrl, let remote = Optional(thumbnail).artworkAt(variant.fetchPixels) else {
                return nil
            }
            guard let fetched = await ArtworkCache.shared.image(
                for: remote,
                maxPixelSize: variant.fetchPixels,
                priority: .visibleContent
            ) else { return nil }
            return fetched
        }
        inFlight[memoryKey as String] = task
        let resolved = await task.value
        inFlight[memoryKey as String] = nil

        guard let image = resolved else {
            misses += 1
            failures += 1
            await index.update(key: candidate.key) { record in
                record.state = .failed
                record.lastFailure = Date()
                record.lastValidated = Date()
            }
            return nil
        }
        hits += 1
        downloads += 1
        memory.setObject(image, forKey: memoryKey, cost: variant.pixels * variant.pixels * 4)
        await persist(image: image, candidate: candidate, variant: variant)
        return image
    }

    private func persist(image: UIImage, candidate: MIEArtworkCandidate, variant: MIEArtworkVariant) async {
        let colors = MIEArtworkColorAnalyzer.colors(from: image)
        let variants: [MIEArtworkVariant] = variant == .foreground
            ? [.tile, .preview, .foreground]
            : [.tile, .preview]
        let directory = self.directory
        let key = candidate.key
        let sourceURL = candidate.thumbnailUrl
        let work = await Task.detached(priority: .utility) { () -> (files: [String: String], hash: String) in
            var files: [String: String] = [:]
            var hash = ""
            for item in variants {
                if let data = MIEImageTools.jpegData(squareImage: image, pixels: item.pixels) {
                    let name = MIEArtworkKey.diskName(for: key, variant: item)
                    let url = directory.appendingPathComponent(name)
                    try? data.write(to: url, options: .atomic)
                    files["\(item.pixels)"] = name
                    if item == .tile {
                        hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    }
                }
            }
            return (files, hash)
        }.value
        await index.update(key: key) { record in
            for (variantKey, file) in work.files { record.files[variantKey] = file }
            record.sourceURL = record.sourceURL ?? sourceURL
            record.width = variant.pixels
            record.height = variant.pixels
            record.contentHash = work.hash
            record.state = work.files.isEmpty ? .failed : .ready
            record.colors = colors
            record.lastAccess = Date()
            record.lastValidated = Date()
            record.lastFailure = nil
        }
        await trimToBudgetIfNeeded()
    }

    /// Ensures a larger variant exists for presentation (e.g. result cover).
    func foregroundImage(for candidate: MIEArtworkCandidate) async -> UIImage? {
        await image(for: candidate, variant: .foreground)
    }

    /// Syncs every discoverable song into the persistent metadata index and
    /// starts incremental preparation in the background.
    @discardableResult
    func register(songs: [Song]) async -> Int {
        let changed = await index.sync(songs: songs)
        if changed > 0 {
            Task(priority: .utility) { [weak self] in
                await self?.prepareMissing(limit: 80)
            }
        }
        return changed
    }

    func startIncrementalPreparation(songs: [Song], limit: Int = 80) async {
        _ = await index.sync(songs: songs)
        let task = Task<Void, Never>(priority: .utility) { [weak self] in
            await self?.prepareMissing(limit: limit)
        }
        preparationTask = task
        await task.value
    }

    /// Downloads and stores missing artworks with bounded concurrency using the
    /// shared ArtworkCache fetcher. Stops when offline or background work is
    /// not permitted. The metadata index stays complete even if this is cut short.
    func prepareMissing(limit: Int = 80) async {
        if Task.isCancelled { return }
        if await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() == false { return }
        if offlineMode { return }
        let pending = await index.pendingEntries(limit: limit)
        guard !pending.isEmpty else { return }
        for record in pending {
            if Task.isCancelled { return }
            if await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() == false { return }
            guard let sourceURL = record.sourceURL,
                  let remote = Optional(sourceURL).artworkAt(Art.row) else { continue }
            let candidate = MIEArtworkCandidate(
                key: record.key,
                thumbnailUrl: sourceURL,
                songId: record.songIds.first ?? record.key,
                title: "",
                artist: ""
            )
            await index.update(key: record.key) { $0.state = .downloading }
            if let image = await ArtworkCache.shared.image(for: remote, maxPixelSize: Art.row, priority: .backgroundRefresh) {
                downloads += 1
                await persist(image: image, candidate: candidate, variant: .tile)
            } else {
                failures += 1
                await index.update(key: record.key) { record in
                    record.state = .failed
                    record.lastFailure = Date()
                }
            }
        }
    }

    func trimToBudgetIfNeeded() async {
        let dir = directory
        let budget = configuration.diskBudgetBytes
        let result: Int = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentAccessDateKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) else { return 0 }
            let jpgs = files.filter { $0.pathExtension.lowercased() == "jpg" }
            var total: Int64 = 0
            var items: [(URL, Int64, Date)] = []
            for url in jpgs {
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentAccessDateKey, .contentModificationDateKey])
                let size = Int64(values?.fileSize ?? 0)
                let date = values?.contentAccessDate ?? values?.contentModificationDate ?? .distantPast
                total += size
                items.append((url, size, date))
            }
            guard total > budget else { return 0 }
            items.sort { $0.2 < $1.2 }
            var removed = 0
            for item in items {
                guard total > budget else { break }
                try? fm.removeItem(at: item.0)
                total -= item.1
                removed += 1
            }
            return removed
        }.value
        if result > 0 {
            _ = await index.reconcileMissingFiles()
        }
    }

    nonisolated private static func directorySize(_ dir: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func diskUsage() async -> Int64 {
        let dir = directory
        return await Task.detached(priority: .utility) {
            Self.directorySize(dir)
        }.value
    }

    func stats() async -> MIEArtworkCacheStats {
        var stats = MIEArtworkCacheStats()
        stats.indexedCount = await index.keyCount()
        stats.cachedCount = await index.cachedKeyCount()
        stats.diskBytes = await diskUsage()
        stats.memoryCount = memory.countLimit > 0 ? memoryCountApprox() : 0
        stats.hits = hits
        stats.misses = misses
        stats.downloads = downloads
        stats.failures = failures
        stats.activeDownloads = inFlight.count
        return stats
    }

    private func memoryCountApprox() -> Int {
        // NSCache has no count API; track by persisted tile count bounded by limit.
        max(0, min(configuration.memoryCountLimit, hits))
    }

    func record(key: String) async -> MIEArtworkRecord? {
        await index.record(for: key)
    }

    /// Testing / debug control: drops memory and disk artwork and rebuilds the
    /// metadata index from the supplied songs.
    func clearAll() async {
        memory.removeAllObjects()
        let dir = directory
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        await index.reset()
        hits = 0; misses = 0; downloads = 0; failures = 0
    }

    func purgeMemory() {
        memory.removeAllObjects()
    }

    func rebuildCache(songs: [Song], limit: Int = 300) async {
        _ = await index.sync(songs: songs)
        _ = await index.reconcileMissingFiles()
        await prepareMissing(limit: limit)
    }
}

// MARK: - Discovery / selection

enum MIEArtworkDiscoveryService {
    /// Merges all library surfaces into one deduplicated song list ordered by
    /// relevance to artwork materialization: recent → liked → history →
    /// playlists → everything else.
    @MainActor
    static func discoverableSongs(library: Library) -> [Song] {
        var seen = Set<String>()
        var result: [Song] = []
        func append(_ songs: [Song], limit: Int? = nil) {
            var added = 0
            for song in songs {
                if seen.insert(song.videoId).inserted {
                    result.append(song)
                    added += 1
                    if let limit, added >= limit { break }
                }
            }
        }
        append(library.recent, limit: 120)
        append(library.liked, limit: 160)
        append(library.history.map(\.song), limit: 160)
        for playlist in library.playlists {
            append(playlist.songs, limit: 40)
        }
        append(library.downloads.map(\.song), limit: 120)
        append(library.allLibrarySongs)
        return result
    }
}

/// Pure selector used by the prompt, processing and result states. It only
/// decides which artwork can be shown; it never changes playlist generation.
struct MIEArtworkSelectionEngine {
    static let maxCandidates = 56

    static func resultKeys(for songs: [Song]) -> [String] {
        var seen = Set<String>()
        var keys: [String] = []
        for song in songs {
            let key = MIEArtworkKey.key(for: song)
            if seen.insert(key).inserted { keys.append(key) }
        }
        return keys
    }

    static func candidates(
        prompt: String,
        seedSongs: [Song],
        previewSongs: [Song],
        resultSongs: [Song],
        maxCount: Int = maxCandidates
    ) -> [MIEArtworkCandidate] {
        let tokens = prompt.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { $0.count >= 3 }
        func score(_ song: Song) -> Int {
            guard !tokens.isEmpty else { return 0 }
            let haystack = "\(song.artist) \(song.title) \(song.albumName ?? "") \(song.genre ?? "")".lowercased()
            return tokens.reduce(0) { $0 + (haystack.contains($1) ? 1 : 0) }
        }
        func make(_ song: Song) -> MIEArtworkCandidate {
            MIEArtworkCandidate(
                key: MIEArtworkKey.key(for: song),
                thumbnailUrl: MIEArtworkKey.thumbnail(for: song),
                songId: song.videoId,
                title: song.title,
                artist: song.artist
            )
        }

        var seen = Set<String>()
        var output: [MIEArtworkCandidate] = []
        func append(_ song: Song) {
            guard output.count < maxCount else { return }
            let key = MIEArtworkKey.key(for: song)
            guard seen.insert(key).inserted else { return }
            output.append(make(song))
        }
        func appendCandidates(_ songs: [Song]) {
            for song in songs { append(song) }
        }

        // 1. Validated result artwork always has priority.
        appendCandidates(resultSongs)

        // 2. If generation has begun resolving candidates, blend them in early
        //    but keep some recent/library anchors first.
        if !previewSongs.isEmpty && resultSongs.isEmpty {
            let seeded = seedSongs
                .enumerated()
                .sorted { lhs, rhs in
                    let ls = score(lhs.element), rs = score(rhs.element)
                    if ls != rs { return ls > rs }
                    return lhs.offset < rhs.offset
                }
                .map(\.element)
            var seedIndex = 0
            var previewIndex = 0
            // Start with a handful of immediately renderable recent artworks.
            while seedIndex < min(8, seeded.count) {
                append(seeded[seedIndex])
                seedIndex += 1
            }
            while output.count < maxCount {
                var added = false
                for _ in 0..<2 where previewIndex < previewSongs.count {
                    append(previewSongs[previewIndex])
                    previewIndex += 1
                    added = true
                }
                if seedIndex < seeded.count {
                    append(seeded[seedIndex])
                    seedIndex += 1
                    added = true
                }
                if !added { break }
            }
        }

        // 3. Seed songs, prompt matches first, preserving recency order.
        let scored = seedSongs.enumerated().sorted { lhs, rhs in
            let ls = score(lhs.element), rs = score(rhs.element)
            if ls != rs { return ls > rs }
            return lhs.offset < rhs.offset
        }
        for item in scored { append(item.element) }
        appendCandidates(previewSongs)
        appendCandidates(resultSongs)
        return output
    }
}
