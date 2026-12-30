import CoreGraphics
import Foundation
import ImageIO
import os

/// Watch-sized artwork only: one small image per request, a bounded memory
/// cache and a bounded disk cache with least-recently-used eviction.
@MainActor
final class LWArtworkCache: ObservableObject {
    static let shared = LWArtworkCache()

    private static let logger = Logger(subsystem: "com.opentune.ios.watch", category: "artwork")

    private struct IndexEntry: Codable, Sendable {
        var artworkID: String
        var fileName: String
        var byteSize: Int64
        var lastAccess: Date
    }

    private let directory: URL
    private let indexURL: URL
    private var index: [String: IndexEntry] = [:]
    private var memory: [String: Data] = [:]
    private var memoryOrder: [String] = []
    private var memoryBytes: Int64 = 0
    private var inFlight: Set<String> = []
    /// Arrivals are coalesced so a burst of artwork does not redraw every view
    /// for each image.
    private var tokenTask: Task<Void, Never>?
    private var indexSaveTask: Task<Void, Never>?

    private let memoryLimitBytes: Int64 = 4_000_000
    private var diskLimitBytes: Int64 = 80_000_000

    /// Asked when an artwork id is not cached. The coordinator sends a request
    /// to the iPhone, including the requested pixel size.
    var onRequest: ((String, Int) -> Void)?

    /// Cover images use a separate slot from small row thumbnails so a blurry
    /// thumbnail can never be shown full screen.
    static func cacheKey(for artworkID: String, pixelSize: Int = 200) -> String {
        pixelSize >= 400 ? artworkID + "#cover" : artworkID
    }

    @Published private(set) var lastError: String?
    /// Bumped whenever artwork arrives, so views showing artwork colours redraw.
    @Published private(set) var updateToken = UUID()

    init(directory: URL = LWStorage.cacheRoot()) {
        self.directory = directory
        self.indexURL = directory.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        loadIndex()
    }

    // MARK: Reading

    func data(for artworkID: String, pixelSize: Int = 200) -> Data? {
        let key = Self.cacheKey(for: artworkID, pixelSize: pixelSize)
        if let cached = memory[key] {
            touchMemory(key)
            return cached
        }
        guard let entry = index[key] else { return nil }
        let url = directory.appendingPathComponent(entry.fileName)
        guard let data = try? Data(contentsOf: url) else {
            index.removeValue(forKey: key)
            saveIndex()
            return nil
        }
        storeInMemory(data, for: key)
        touchDisk(key)
        return data
    }

    /// Decoded image for SwiftUI `Image(decorative:scale:)`. Never UIKit.
    func cgImage(for artworkID: String, pixelSize: Int = 200) -> CGImage? {
        guard let data = data(for: artworkID, pixelSize: pixelSize) else { return nil }
        return Self.decode(data)
    }

    func has(artworkID: String, pixelSize: Int = 200) -> Bool {
        let key = Self.cacheKey(for: artworkID, pixelSize: pixelSize)
        return index[key] != nil || memory[key] != nil
    }

    /// Asks the iPhone for artwork that is not here yet. Repeated requests for
    /// the same id and size are dropped.
    func request(_ artworkID: String, pixelSize: Int = 200) {
        guard !artworkID.isEmpty else { return }
        let key = Self.cacheKey(for: artworkID, pixelSize: pixelSize)
        guard !has(artworkID: artworkID, pixelSize: pixelSize), !inFlight.contains(key) else { return }
        inFlight.insert(key)
        if artworkID.hasPrefix("http://") || artworkID.hasPrefix("https://") {
            Task { @MainActor [weak self] in
                guard let self, let url = URL(string: artworkID) else { return }
                do {
                    let (data, response) = try await URLSession.shared.data(from: url)
                    guard let http = response as? HTTPURLResponse,
                          (200..<300).contains(http.statusCode), !data.isEmpty else {
                        self.markFailed(artworkID, pixelSize: pixelSize)
                        return
                    }
                    self.store(data: data, for: artworkID, pixelSize: pixelSize)
                } catch {
                    self.markFailed(artworkID, pixelSize: pixelSize)
                }
            }
            return
        }
        onRequest?(artworkID, pixelSize)
        // A lost request must not block future attempts forever.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, !self.has(artworkID: artworkID, pixelSize: pixelSize) else { return }
            self.inFlight.remove(key)
        }
    }

    // MARK: Writing

    func store(_ transfer: LWArtworkTransfer) {
        let key = Self.cacheKey(for: transfer.artworkID, pixelSize: transfer.pixelSize)
        inFlight.remove(key)
        guard !transfer.data.isEmpty else { return }
        let fileName = Self.fileName(for: key)
        let url = directory.appendingPathComponent(fileName)
        do {
            try transfer.data.write(to: url, options: .atomic)
        } catch {
            lastError = "Artwork could not be saved."
            Self.logger.error("Artwork write failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        index[key] = IndexEntry(
            artworkID: key,
            fileName: fileName,
            byteSize: Int64(transfer.data.count),
            lastAccess: Date()
        )
        storeInMemory(transfer.data, for: key)
        evictDiskIfNeeded()
        scheduleIndexSave()
        scheduleTokenUpdate()
    }

    private func scheduleIndexSave() {
        indexSaveTask?.cancel()
        indexSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            self.saveIndex()
        }
    }

    private func scheduleTokenUpdate() {
        guard tokenTask == nil else { return }
        tokenTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard let self else { return }
            self.tokenTask = nil
            self.updateToken = UUID()
        }
    }

    func store(data: Data, for artworkID: String, pixelSize: Int = 200) {
        store(LWArtworkTransfer(artworkID: artworkID, data: data, pixelSize: pixelSize))
    }

    func markFailed(_ artworkID: String, pixelSize: Int = 200) {
        inFlight.remove(Self.cacheKey(for: artworkID, pixelSize: pixelSize))
    }

    func purge() {
        tokenTask?.cancel()
        tokenTask = nil
        indexSaveTask?.cancel()
        indexSaveTask = nil
        memory.removeAll()
        memoryOrder.removeAll()
        memoryBytes = 0
        for entry in index.values {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry.fileName))
        }
        index.removeAll()
        saveIndex()
        LWArtworkStore.shared.clear()
        updateToken = UUID()
    }

    func usageBytes() -> Int64 {
        index.values.reduce(0) { $0 + $1.byteSize }
    }

    func setDiskLimit(_ bytes: Int64) {
        diskLimitBytes = max(5_000_000, bytes)
        evictDiskIfNeeded()
    }

    // MARK: Memory

    private func storeInMemory(_ data: Data, for artworkID: String) {
        if memory[artworkID] != nil {
            removeFromMemory(artworkID)
        }
        memory[artworkID] = data
        memoryOrder.append(artworkID)
        memoryBytes += Int64(data.count)
        while memoryBytes > memoryLimitBytes, let oldest = memoryOrder.first {
            removeFromMemory(oldest)
        }
    }

    private func touchMemory(_ artworkID: String) {
        guard memory[artworkID] != nil else { return }
        memoryOrder.removeAll { $0 == artworkID }
        memoryOrder.append(artworkID)
    }

    private func removeFromMemory(_ artworkID: String) {
        if let data = memory.removeValue(forKey: artworkID) {
            memoryBytes -= Int64(data.count)
        }
        memoryOrder.removeAll { $0 == artworkID }
    }

    // MARK: Disk

    private func touchDisk(_ artworkID: String) {
        guard var entry = index[artworkID] else { return }
        entry.lastAccess = Date()
        index[artworkID] = entry
    }

    private func evictDiskIfNeeded() {
        var total = usageBytes()
        guard total > diskLimitBytes else { return }
        let ordered = index.values.sorted { $0.lastAccess < $1.lastAccess }
        for entry in ordered where total > diskLimitBytes {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(entry.fileName))
            index.removeValue(forKey: entry.artworkID)
            removeFromMemory(entry.artworkID)
            total -= entry.byteSize
        }
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let entries = try? LCWCodec.decode([IndexEntry].self, from: data) else {
            index = [:]
            return
        }
        index = Dictionary(entries.map { ($0.artworkID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func saveIndex() {
        do {
            let data = try LCWCodec.encode(Array(index.values))
            try data.write(to: indexURL, options: .atomic)
        } catch {
            Self.logger.error("Artwork index write failed")
        }
    }

    // MARK: Utilities

    static func fileName(for artworkID: String) -> String {
        LCWSecurity.sha256Hex(artworkID) + ".img"
    }

    static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
            return nil
        }
        return image
    }
}
