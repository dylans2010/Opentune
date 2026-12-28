import Foundation
import Observation
import OSLog
import UIKit

/// Bounded, content-addressed cache of small watch-sized artwork thumbnails.
/// Full-resolution artwork is never sent in bulk; images are downscaled and
/// evicted LRU when the cache limit is reached.
@MainActor
@Observable
final class WSEArtworkManager {
    static let shared = WSEArtworkManager()

    private(set) var totalBytes: Int64 = 0
    private(set) var itemCount = 0

    @ObservationIgnored private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.artwork")
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let limitBytes: Int64
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private var memoSizes: [String: Int64] = [:]

    init(
        directory: URL = WSEArtworkManager.defaultDirectory(),
        limitBytes: Int64 = 100 * 1024 * 1024
    ) {
        self.directory = directory
        self.limitBytes = limitBytes
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        refreshUsage()
    }

    static func defaultDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return caches
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("WatchArtwork", isDirectory: true)
    }

    static func cacheKey(for artworkID: String) -> String {
        WSESecurity.sha256Hex(artworkID)
    }

    func cachedData(for artworkID: String) -> Data? {
        let url = fileURL(for: artworkID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    /// Returns a downscaled JPEG for the given artwork URL/identifier, fetching
    /// it once when missing. Returns nil when no artwork can be loaded; nothing
    /// is invented.
    func thumbnail(for artworkID: String, pixelSize: Int = 200) async -> Data? {
        guard !artworkID.isEmpty else { return nil }
        if let cached = cachedData(for: artworkID) {
            return cached
        }
        guard !inFlight.contains(artworkID) else { return nil }
        guard let url = URL(string: artworkID), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return nil
        }
        inFlight.insert(artworkID)
        defer { inFlight.remove(artworkID) }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            let target = max(64, min(pixelSize, 300))
            guard let scaled = Self.downscale(data, maxPixel: target) else { return nil }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? scaled.write(to: fileURL(for: artworkID), options: .atomic)
            refreshUsage()
            enforceLimit()
            return scaled
        } catch {
            logger.debug("artwork fetch failed")
            return nil
        }
    }

    static func downscale(_ data: Data, maxPixel: Int) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, CGFloat(maxPixel) / longest)
        let target = CGSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.72)
    }

    func clear() {
        let manager = FileManager.default
        if let contents = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in contents {
                try? manager.removeItem(at: url)
            }
        }
        refreshUsage()
    }

    func refreshUsage() {
        let manager = FileManager.default
        memoSizes.removeAll()
        var total: Int64 = 0
        var count = 0
        if let contents = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) {
            for url in contents {
                let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                memoSizes[url.lastPathComponent] = size
                total += size
                count += 1
            }
        }
        totalBytes = total
        itemCount = count
    }

    private func enforceLimit() {
        guard totalBytes > limitBytes else { return }
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else { return }
        let ordered = contents.sorted { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return l < r
        }
        var current = totalBytes
        for url in ordered where current > limitBytes {
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            try? manager.removeItem(at: url)
            current -= size
        }
        refreshUsage()
    }

    private func fileURL(for artworkID: String) -> URL {
        directory.appendingPathComponent(Self.cacheKey(for: artworkID)).appendingPathExtension("jpg")
    }
}
