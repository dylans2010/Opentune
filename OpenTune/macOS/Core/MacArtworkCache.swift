import AppKit
import CoreImage
import Foundation
import ImageIO
import OpenTuneCore

/// macOS memory + disk artwork cache backed by `NSImage`, mirroring the iOS
/// `ArtworkCache` bucketed sizing and `Caches/OpenTune/Artwork` storage.
actor MacArtworkCache {
    static let shared = MacArtworkCache()

    nonisolated(unsafe) private let memory: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = CachePolicy.artwork.maxMemoryEntries
        cache.totalCostLimit = Int(CachePolicy.artwork.maxMemoryBytes)
        return cache
    }()

    nonisolated static let sharedCIContext = CIContext(options: [
        .useSoftwareRenderer: false,
        .cacheIntermediates: false,
    ])

    let directory: URL
    private var inFlightImages: [String: Task<NSImage?, Never>] = [:]
    private var inFlightRaw: [String: Task<Data?, Never>] = [:]

    private var artworkTints: [String: SIMD3<Double>] = [:]

    func tint(for url: URL) async -> SIMD3<Double>? {
        let key = url.absoluteString
        if let cached = artworkTints[key] { return cached }
        guard let artwork = await image(for: url, maxPixelSize: Art.row) else { return nil }
        if let cached = artworkTints[key] { return cached }
        let tint = await Task.detached(priority: .utility) { Self.sampleTint(artwork) }.value
        if let tint {
            if artworkTints.count >= 128, let keyToEvict = artworkTints.keys.first {
                artworkTints.removeValue(forKey: keyToEvict)
            }
            artworkTints[key] = tint
        }
        return tint
    }

    private nonisolated static func sampleTint(_ artwork: NSImage) -> SIMD3<Double>? {
        guard let source = artwork.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        return pixel.withUnsafeMutableBytes { storage in
            guard let context = CGContext(
                data: storage.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return nil }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let bytes = storage.bindMemory(to: UInt8.self)
            let alpha = Double(bytes[3])
            guard alpha > 0 else { return nil }
            return SIMD3(Double(bytes[0]) / alpha, Double(bytes[1]) / alpha, Double(bytes[2]) / alpha)
        }
    }

    init(directory: URL? = nil) {
        let resolved = directory ?? OpenTuneCacheLocations.directory(for: .artwork)
        try? FileManager.default.createDirectory(at: resolved, withIntermediateDirectories: true)
        self.directory = resolved
    }

    nonisolated static func cacheKey(for url: URL, maxPixelSize: Int?) -> String {
        let bucket = Art.bucket(for: maxPixelSize ?? ArtworkURL.declaredMaxPixels(in: url.absoluteString))
        return "\(url.absoluteString)#\(bucket)"
    }

    nonisolated func cachedImage(for url: URL, maxPixelSize: Int? = nil) -> NSImage? {
        let key = Self.cacheKey(for: url, maxPixelSize: maxPixelSize) as NSString
        return memory.object(forKey: key)
    }

    func image(for urlString: String?, maxPixelSize: Int = Art.card) async -> NSImage? {
        guard let url = urlString.artworkAt(maxPixelSize) else { return nil }
        return await image(for: url, maxPixelSize: maxPixelSize)
    }

    func image(for url: URL, maxPixelSize: Int? = nil) async -> NSImage? {
        let bucket = Art.bucket(for: maxPixelSize ?? ArtworkURL.declaredMaxPixels(in: url.absoluteString))
        let key = Self.cacheKey(for: url, maxPixelSize: bucket)
        if let hit = memory.object(forKey: key as NSString) {
            return hit
        }
        if let existing = inFlightImages[key] {
            return await existing.value
        }

        let diskURL = diskFileURL(forKey: key)
        let task = Task<NSImage?, Never> {
            if let diskData = try? Data(contentsOf: diskURL),
               let decoded = await Task.detached(priority: .utility, operation: {
                   Self.downsampled(data: diskData, url: url, maxPixelSize: bucket)
               }).value {
                return decoded
            }

            guard let fetchedData = await rawImageData(for: url, diskURL: diskURL) else {
                return nil
            }
            return await Task.detached(priority: .utility) {
                Self.downsampled(data: fetchedData, url: url, maxPixelSize: bucket)
            }.value
        }

        inFlightImages[key] = task
        let result = await task.value
        inFlightImages[key] = nil

        if let result {
            let cost = estimatedMemoryBytes(for: result)
            memory.setObject(result, forKey: key as NSString, cost: cost)
        }
        return result
    }

    func prefetch(urlStrings: [String], pixelSize: Int = Art.row) async {
        for raw in urlStrings {
            guard let url = Optional(raw).artworkAt(pixelSize) else { continue }
            _ = await image(for: url, maxPixelSize: pixelSize)
        }
    }

    nonisolated func purgeMemory() {
        memory.removeAllObjects()
    }

    func clearAll() {
        memory.removeAllObjects()
        inFlightImages.values.forEach { $0.cancel() }
        inFlightImages.removeAll()
        inFlightRaw.values.forEach { $0.cancel() }
        inFlightRaw.removeAll()
        if let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles
        ) {
            for file in files {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    nonisolated static func downsampled(data: Data, url: URL, maxPixelSize: Int) -> NSImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return NSImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(32, maxPixelSize),
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }
        return NSImage(data: data)
    }

    private func rawImageData(for url: URL, diskURL: URL) async -> Data? {
        let key = url.absoluteString
        if let existing = inFlightRaw[key] {
            return await existing.value
        }
        let task = Task<Data?, Never> {
            if url.isFileURL {
                return try? Data(contentsOf: url)
            }
            var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await OpenTuneNetwork.artworkSession.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty else {
                return nil
            }
            try? data.write(to: diskURL, options: .atomic)
            return data
        }
        inFlightRaw[key] = task
        let data = await task.value
        inFlightRaw[key] = nil
        return data
    }

    private func diskFileURL(forKey key: String) -> URL {
        let digest = CacheStorage.fnv1a(key)
        return directory.appendingPathComponent("\(digest).img")
    }

    private func estimatedMemoryBytes(for image: NSImage) -> Int {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return Int(image.size.width * image.size.height * 4)
        }
        return cg.bytesPerRow * cg.height
    }
}

/// Pre-blurred `NSImage` cache using CoreImage `CIGaussianBlur` so `MacPlayerView`
/// and `MacRootView` can render smooth, zero-lag backdrops without live `.blur`.
actor MacBlurredArtworkCache {
    static let shared = MacBlurredArtworkCache()

    nonisolated(unsafe) private let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        return cache
    }()

    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    nonisolated func purgeMemory() {
        cache.removeAllObjects()
    }

    nonisolated func cachedImage(for urlString: String?) -> NSImage? {
        guard let url = urlString.artworkAt(Art.row) else { return nil }
        return cache.object(forKey: url.absoluteString as NSString)
    }

    func image(for urlString: String?) async -> NSImage? {
        guard let url = urlString.artworkAt(Art.row) else { return nil }
        let key = url.absoluteString
        if let hit = cache.object(forKey: key as NSString) {
            return hit
        }
        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task<NSImage?, Never> {
            guard let source = await MacArtworkCache.shared.image(for: url, maxPixelSize: Art.row) else {
                return nil
            }
            return await Task.detached(priority: .userInitiated) {
                Self.blurred(source)
            }.value
        }

        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result {
            cache.setObject(result, forKey: key as NSString)
        }
        return result
    }

    private nonisolated static func blurred(_ image: NSImage) -> NSImage? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let side = 96
        guard let context = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .medium
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        context.draw(cgImage, in: rect)
        guard let small = context.makeImage() else { return nil }

        let blurred = CIImage(cgImage: small)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 12)
            .cropped(to: rect)
        guard let output = MacArtworkCache.sharedCIContext.createCGImage(blurred, from: rect) else {
            return nil
        }
        return NSImage(cgImage: output, size: NSSize(width: side, height: side))
    }
}
