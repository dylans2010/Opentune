import Foundation
import WatchFaceKitCore

/// Stores validated downloaded templates in Application Support so they stay
/// available offline and across app restarts.
///
/// Layout: `Application Support/OpenTune/WatchFaces/TemplateCache/`
/// - `index.json` (manifest codec, channel `cache`)
/// - `<safe-template-id>-v<version>.watchface`
///
/// Writes are atomic. A download is verified before it becomes visible in the
/// index, so an interrupted transfer can never look installable. Corrupted
/// entries are detected on read and removed so they are downloaded again.
public actor WFKTemplateCacheManager {
    public nonisolated let directory: URL
    private let now: @Sendable () -> Date

    public init(directory: URL? = nil, now: @escaping @Sendable () -> Date = Date.init) {
        self.directory = (directory ?? WFKTemplateCacheManager.defaultDirectory()).standardizedFileURL
        self.now = now
    }

    public nonisolated static func defaultDirectory() -> URL {
        WFKStorageManager.defaultRoot()
            .appendingPathComponent(WFKConstants.templateCacheFolder, isDirectory: true)
    }

    public nonisolated var indexURL: URL {
        directory.appendingPathComponent("index.json")
    }

    /// Deterministic, safe cache file name for a template version.
    public nonisolated static func cacheFileName(for descriptor: WFKNativeTemplateDescriptor) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_.")
        let lowered = descriptor.id.lowercased()
        var safe = String(String.UnicodeScalarView(lowered.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? scalar : "-"
        }))
        safe = safe.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        if safe.isEmpty { safe = "template" }
        safe = String(safe.prefix(64))
        return "\(safe)-v\(max(descriptor.resourceVersion, 0)).\(WFKConstants.nativeFaceExtension)"
    }

    public nonisolated func fileURL(for fileName: String) -> URL? {
        guard WFKPackageValidator.isSafeFileName(fileName),
              (fileName as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension else {
            return nil
        }
        return directory.appendingPathComponent(fileName)
    }

    // MARK: Index

    /// Descriptors recorded in the cache index. Entries are re-validated by the
    /// resolver against the actual file before any installation is offered.
    public func cachedDescriptors() -> [WFKNativeTemplateDescriptor] {
        loadIndex()
    }

    /// Returns the cached copy of a remote template when it matches id, version
    /// and checksum and still passes integrity validation. A corrupted cached
    /// file is removed so the next preparation downloads a fresh copy.
    public func cachedDescriptor(matching remote: WFKNativeTemplateDescriptor) -> WFKNativeTemplateDescriptor? {
        guard let expected = WFKTemplateIntegrityValidator.normalizeChecksum(remote.sha256) else { return nil }
        let index = loadIndex()
        guard let cached = index.first(where: {
            $0.id == remote.id && $0.resourceVersion == remote.resourceVersion && $0.sha256 == expected
        }), let url = fileURL(for: cached.fileName) else {
            return nil
        }
        let verification = WFKTemplateIntegrityValidator.verify(
            at: url,
            expectedSHA256: expected,
            expectedSizeBytes: cached.fileSizeBytes > 0 ? cached.fileSizeBytes : nil
        )
        if verification.isValid {
            return cached
        }
        try? FileManager.default.removeItem(at: url)
        var updated = index.filter { $0.fileName != cached.fileName }
        updated.removeAll { $0.id == cached.id }
        try? saveIndex(updated)
        return nil
    }

    // MARK: Storing downloads

    /// Verifies downloaded bytes against the catalog checksum and size, writes
    /// them atomically, then updates the cache index. Throws
    /// `WFKError.templateIntegrityMismatch` when the bytes do not match.
    @discardableResult
    public func storeDownloadedData(
        _ data: Data,
        descriptor remote: WFKNativeTemplateDescriptor
    ) throws -> WFKNativeTemplateDescriptor {
        guard let expected = WFKTemplateIntegrityValidator.normalizeChecksum(remote.sha256) else {
            throw WFKError.templateIntegrityMismatch(remote.id)
        }
        guard !data.isEmpty, data.count <= WFKConstants.maxNativeFaceBytes else {
            throw WFKError.templateIntegrityMismatch(remote.id)
        }
        let verification = WFKTemplateIntegrityValidator.verify(
            data: data,
            expectedSHA256: expected,
            expectedSizeBytes: remote.fileSizeBytes > 0 ? remote.fileSizeBytes : nil
        )
        guard verification.isValid, let actualSize = verification.actualSizeBytes else {
            throw WFKError.templateIntegrityMismatch(verification.issue?.message ?? remote.id)
        }
        try ensureCapacity(additionalBytes: actualSize)

        let fm = FileManager.default
        let fileName = WFKTemplateCacheManager.cacheFileName(for: remote)
        let destination = directory.appendingPathComponent(fileName)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
        } catch {
            throw WFKError.persistenceFailed("The watch face template could not be saved on this iPhone.")
        }

        var stored = remote
        stored.distributionSource = .cached
        stored.origin = .downloaded
        stored.fileName = fileName
        stored.fileSizeBytes = actualSize
        stored.sha256 = expected
        stored.validationStatus = .validated
        stored.validatedAt = now()

        var index = loadIndex().filter { $0.id != stored.id }
        index.append(stored)
        index.sort { $0.id < $1.id }
        do {
            try saveIndex(index)
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
        pruneFiles(keeping: Set(index.map(\.fileName)))
        return stored
    }

    // MARK: Removal

    public func removeDescriptor(id: String) {
        var index = loadIndex()
        let removed = index.filter { $0.id == id }
        index.removeAll { $0.id == id }
        try? saveIndex(index)
        for descriptor in removed {
            if let url = fileURL(for: descriptor.fileName) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Removes every cached template and the manifest cache file. Returns the
    /// estimated number of bytes freed.
    @discardableResult
    public func clear() -> Int64 {
        let freed = usageBytes()
        let fm = FileManager.default
        if let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in entries where WFKPackageValidator.isSafeFileName(url.lastPathComponent) {
                try? fm.removeItem(at: url)
            }
        }
        return freed
    }

    public func usageBytes() -> Int64 {
        WFKStorageManager.directorySize(directory)
    }

    // MARK: Private

    private func loadIndex() -> [WFKNativeTemplateDescriptor] {
        guard let data = try? Data(contentsOf: indexURL),
              let manifest = try? WFKNativeTemplateManifestCodec.decode(data) else {
            return []
        }
        return manifest.templates.map { descriptor in
            var copy = descriptor
            copy.distributionSource = .cached
            copy.origin = .downloaded
            return copy
        }
    }

    private func saveIndex(_ descriptors: [WFKNativeTemplateDescriptor]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let manifest = WFKNativeTemplateManifest(
            channel: "cache",
            generatedAt: now(),
            templates: descriptors
        )
        let data = try WFKNativeTemplateManifestCodec.encode(manifest)
        try data.write(to: indexURL, options: .atomic)
    }

    private func pruneFiles(keeping names: Set<String>) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        for name in entries where name != "index.json" && !names.contains(name) {
            guard WFKPackageValidator.isSafeFileName(name),
                  (name as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension else {
                continue
            }
            try? fm.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private func ensureCapacity(additionalBytes: Int64) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let probe = fm.fileExists(atPath: directory.path) ? directory : URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        guard let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
              let available = values.volumeAvailableCapacity, available > 0 else {
            return
        }
        let reserve: Int64 = 512 * 1024
        if Int64(available) < additionalBytes + reserve {
            throw WFKError.insufficientStorage(requiredBytes: additionalBytes, availableBytes: Int64(available))
        }
    }
}
