import Foundation
import WatchFaceKitCore

/// Local-first, versioned file storage for WatchFaceKit.
///
/// Layout (all under Application Support/OpenTune[/Watch]/WatchFaces):
/// - `designs.json`  saved designs + imported native template metadata
/// - `designs-backup.json` previous good store (rotated on every save)
/// - `configuration.json` Watch Face Settings + editor preferences
/// - `outbox.json` pending WatchConnectivity changes
/// - `artwork/` selected artwork files (bounded by design references)
/// - `native/` imported `.watchface` packages
/// - `Incoming/` staged imports (never executed, only validated)
///
/// Cache layout (Caches/OpenTune/WatchFaces): `Previews/`, `Exports/`.
public actor WFKStorageManager {
    public nonisolated let root: URL
    public nonisolated let cacheRoot: URL
    public nonisolated let groupRoot: URL?

    public init(
        root: URL = WFKStorageManager.defaultRoot(),
        cacheRoot: URL = WFKStorageManager.defaultCacheRoot(),
        groupRoot: URL? = WFKStorageManager.defaultGroupRoot()
    ) {
        self.root = root.standardizedFileURL
        self.cacheRoot = cacheRoot.standardizedFileURL
        self.groupRoot = groupRoot?.standardizedFileURL
    }

    // MARK: Locations

    public nonisolated static func defaultRoot() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        #if os(watchOS)
        return support.appendingPathComponent("OpenTune/Watch/WatchFaces", isDirectory: true)
        #else
        return support.appendingPathComponent(WFKConstants.storageFolder, isDirectory: true)
        #endif
    }

    public nonisolated static func defaultCacheRoot() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        #if os(watchOS)
        return caches.appendingPathComponent("OpenTune/Watch/WatchFaces", isDirectory: true)
        #else
        return caches.appendingPathComponent("OpenTune/WatchFaces", isDirectory: true)
        #endif
    }

    public nonisolated static func defaultGroupRoot() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WFKConstants.appGroupID)?
            .appendingPathComponent(WFKConstants.appGroupFolder, isDirectory: true)
    }

    public nonisolated var designsURL: URL { root.appendingPathComponent("designs.json") }
    public nonisolated var designsBackupURL: URL { root.appendingPathComponent("designs-backup.json") }
    public nonisolated var configurationURL: URL { root.appendingPathComponent("configuration.json") }
    public nonisolated var outboxURL: URL { root.appendingPathComponent("outbox.json") }
    public nonisolated var artworkDirectory: URL { root.appendingPathComponent("artwork", isDirectory: true) }
    public nonisolated var nativeDirectory: URL { root.appendingPathComponent("native", isDirectory: true) }
    public nonisolated var incomingDirectory: URL { root.appendingPathComponent("Incoming", isDirectory: true) }
    public nonisolated var previewsDirectory: URL { cacheRoot.appendingPathComponent("Previews", isDirectory: true) }
    public nonisolated var exportsDirectory: URL { cacheRoot.appendingPathComponent("Exports", isDirectory: true) }

    // MARK: File name helpers

    public nonisolated static func safeArtworkExtension(_ ext: String) -> String {
        switch ext.lowercased() {
        case "png": return "png"
        case "heic", "heif": return "heic"
        default: return "jpg"
        }
    }

    public nonisolated static func newArtworkFileName(extension ext: String = "jpg") -> String {
        "wfk-\(UUID().uuidString.lowercased()).\(safeArtworkExtension(ext))"
    }

    public nonisolated static func safeCacheKey(_ key: String) -> String {
        let allowed = key.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
        }
        let value = String(String.UnicodeScalarView(allowed))
        let trimmed = String(value.prefix(80))
        return trimmed.isEmpty ? "preview" : trimmed
    }

    public nonisolated static func isInside(_ url: URL, directory: URL) -> Bool {
        let target = url.standardizedFileURL.path
        let base = directory.standardizedFileURL.path
        return target.hasPrefix(base + "/") && !target.contains("/../")
    }

    /// Reads a bounded, regular, non-symlink file. Rejects anything else with a
    /// structured WFKError so importers can surface a recovery action.
    public nonisolated static func readBoundedData(at url: URL, maxBytes: Int) throws -> Data {
        guard url.isFileURL else { throw WFKError.importUnsafePath }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let values = try? url.resourceValues(forKeys: keys)
        guard let values else { throw WFKError.importUnreadable }
        if values.isSymbolicLink == true { throw WFKError.importUnsafePath }
        guard values.isRegularFile == true else { throw WFKError.importUnreadable }
        if let size = values.fileSize, size > maxBytes {
            throw WFKError.importTooLarge(limitBytes: maxBytes, actualBytes: size)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw WFKError.importUnreadable
        }
        if data.count > maxBytes {
            throw WFKError.importTooLarge(limitBytes: maxBytes, actualBytes: data.count)
        }
        return data
    }

    public nonisolated static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]) else { continue }
            if values.isSymbolicLink == true { continue }
            if values.isRegularFile == true, let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    // MARK: Directory + capacity

    public func prepare() throws {
        let fm = FileManager.default
        do {
            for directory in [root, artworkDirectory, nativeDirectory, incomingDirectory, previewsDirectory, exportsDirectory] {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            var resource = URLResourceValues()
            resource.isExcludedFromBackup = true
            var cache = cacheRoot
            try? cache.setResourceValues(resource)
        } catch {
            throw WFKError.persistenceFailed("Could not prepare Watch Face storage.")
        }
    }

    private func ensureCapacity(additionalBytes: Int64) throws {
        let needed = max(0, additionalBytes)
        let url: URL = FileManager.default.fileExists(atPath: root.path) ? root : URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
              let available = values.volumeAvailableCapacity, available > 0 else {
            return
        }
        let reserve: Int64 = 512 * 1024
        if Int64(available) < needed + reserve {
            throw WFKError.insufficientStorage(requiredBytes: needed, availableBytes: Int64(available))
        }
    }

    private func writeAtomic(_ data: Data, to url: URL, additionalBytes: Int64? = nil) throws {
        try ensureCapacity(additionalBytes: additionalBytes ?? Int64(data.count))
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch let error as WFKError {
            throw error
        } catch {
            throw WFKError.persistenceFailed("Could not write Watch Face data.")
        }
    }

    // MARK: Design store

    public func loadDocument() throws -> WFKDesignStoreDocument {
        let fm = FileManager.default
        guard fm.fileExists(atPath: designsURL.path) else { return .empty }
        let data: Data
        do {
            data = try Data(contentsOf: designsURL)
        } catch {
            throw WFKError.persistenceFailed("Could not read saved watch faces.")
        }
        do {
            return try WFKDesignStoreCodec.decode(from: data)
        } catch let error as WFKError {
            backupDamagedStore(data)
            throw error
        } catch {
            backupDamagedStore(data)
            throw WFKError.corruptedConfiguration("Saved watch faces could not be read.")
        }
    }

    private func backupDamagedStore(_ data: Data) {
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = root.appendingPathComponent("designs-damaged-\(stamp).json")
        try? data.write(to: backup, options: .atomic)
    }

    public func saveDocument(_ document: WFKDesignStoreDocument) throws {
        let data = try WFKDesignStoreCodec.encode(document)
        let fm = FileManager.default
        if fm.fileExists(atPath: designsURL.path), let previous = try? Data(contentsOf: designsURL) {
            try? previous.write(to: designsBackupURL, options: .atomic)
        }
        try writeAtomic(data, to: designsURL)
        WFKLog.storage.debug("Saved store with \(document.designs.count, privacy: .public) designs")
    }

    public func loadConfiguration() -> WFKConfiguration {
        guard let data = try? Data(contentsOf: configurationURL),
              let config = try? WFKDesignCodec.decoder().decode(WFKConfiguration.self, from: data),
              config.schemaVersion <= WFKConstants.schemaVersion else {
            return WFKConfiguration()
        }
        return config
    }

    public func saveConfiguration(_ configuration: WFKConfiguration) throws {
        var copy = configuration
        copy.schemaVersion = WFKConstants.schemaVersion
        let data: Data
        do {
            data = try WFKDesignCodec.encoder().encode(copy)
        } catch {
            throw WFKError.persistenceFailed("Could not encode Watch Face settings.")
        }
        try writeAtomic(data, to: configurationURL)
    }

    // MARK: Outbox

    public func loadOutbox() -> WFKOutboxDocument {
        guard let data = try? Data(contentsOf: outboxURL) else { return .empty }
        return WFKOutboxCodec.decode(from: data)
    }

    @discardableResult
    public func saveOutbox(_ document: WFKOutboxDocument) -> Bool {
        guard let data = WFKOutboxCodec.encode(document) else { return false }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: outboxURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // MARK: Artwork

    @discardableResult
    public func storeArtwork(_ data: Data, fileName: String? = nil) throws -> String {
        let name: String
        if let fileName, WFKPackageValidator.isSafeFileName(fileName) {
            name = fileName
        } else {
            name = WFKStorageManager.newArtworkFileName()
        }
        try writeAtomic(data, to: artworkDirectory.appendingPathComponent(name))
        return name
    }

    public func artworkData(fileName: String) -> Data? {
        guard WFKPackageValidator.isSafeFileName(fileName) else { return nil }
        return try? Data(contentsOf: artworkDirectory.appendingPathComponent(fileName))
    }

    public nonisolated func artworkURL(fileName: String) -> URL? {
        guard WFKPackageValidator.isSafeFileName(fileName) else { return nil }
        let url = artworkDirectory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func artworkExists(fileName: String) -> Bool {
        guard WFKPackageValidator.isSafeFileName(fileName) else { return false }
        return FileManager.default.fileExists(atPath: artworkDirectory.appendingPathComponent(fileName).path)
    }

    public func artworkFileNames() -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: artworkDirectory.path) else { return [] }
        return names.filter { WFKPackageValidator.isSafeFileName($0) }
    }

    public func removeArtwork(fileName: String) {
        guard WFKPackageValidator.isSafeFileName(fileName) else { return }
        try? FileManager.default.removeItem(at: artworkDirectory.appendingPathComponent(fileName))
    }

    /// Deletes artwork files not referenced by any saved design. Returns the
    /// number of bytes reclaimed.
    @discardableResult
    public func pruneOrphanArtwork(keeping referenced: Set<String>) -> Int64 {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: artworkDirectory.path) else { return 0 }
        var freed: Int64 = 0
        for name in names where WFKPackageValidator.isSafeFileName(name) && !referenced.contains(name) {
            let url = artworkDirectory.appendingPathComponent(name)
            let size = WFKStorageManager.directorySize(url)
            if (try? fm.removeItem(at: url)) != nil {
                freed += max(size, Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
            }
        }
        return freed
    }

    public func artworkBytes() -> Int64 {
        WFKStorageManager.directorySize(artworkDirectory)
    }

    /// Copies prepared artwork into the App Group so the complication
    /// extension can render it without touching the app container.
    @discardableResult
    public func publishGroupArtwork(_ data: Data, fileName: String) -> Bool {
        WFKSharedSnapshotStore.storeArtwork(data, fileName: fileName)
    }

    public func removeGroupArtwork(fileName: String) {
        guard WFKPackageValidator.isSafeFileName(fileName), let directory = WFKSharedSnapshotStore.artworkDirectory() else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(fileName))
    }

    // MARK: Native templates

    /// Copies a validated `.watchface` package (file or directory package)
    /// into the native folder. The caller validates the content first.
    @discardableResult
    public func storeNativeTemplateFile(from sourceURL: URL, fileName: String) throws -> String {
        guard WFKPackageValidator.isSafeFileName(fileName),
              (fileName as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension else {
            throw WFKError.importUnsafePath
        }
        let destination = nativeDirectory.appendingPathComponent(fileName)
        let isDirectory = (try? sourceURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let size = WFKStorageManager.directorySize(sourceURL)
        if size > Int64(WFKConstants.maxNativeFaceBytes) {
            throw WFKError.importTooLarge(limitBytes: WFKConstants.maxNativeFaceBytes, actualBytes: Int(size))
        }
        try ensureCapacity(additionalBytes: size)
        do {
            try FileManager.default.createDirectory(at: nativeDirectory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destination)
            _ = isDirectory
            return fileName
        } catch {
            throw WFKError.persistenceFailed("Could not store the watch face package.")
        }
    }

    public nonisolated func nativeTemplateURL(fileName: String) -> URL? {
        guard WFKPackageValidator.isSafeFileName(fileName),
              (fileName as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension else { return nil }
        let url = nativeDirectory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func nativeTemplateExists(fileName: String) -> Bool {
        nativeTemplateURL(fileName: fileName) != nil
    }

    public func removeNativeTemplate(fileName: String) {
        guard WFKPackageValidator.isSafeFileName(fileName) else { return }
        try? FileManager.default.removeItem(at: nativeDirectory.appendingPathComponent(fileName))
    }

    // MARK: Incoming + exports

    /// Stages an incoming file inside the app's Incoming folder with a safe
    /// name. Used for document picker hand-off and WatchConnectivity files.
    @discardableResult
    public func stageIncomingFile(from sourceURL: URL) throws -> URL {
        guard sourceURL.isFileURL else { throw WFKError.importUnsafePath }
        let ext = sourceURL.pathExtension.lowercased().filter { $0.isLetter || $0.isNumber }
        let incomingSize = WFKStorageManager.directorySize(sourceURL)
        if incomingSize > Int64(WFKConstants.maxNativeFaceBytes) {
            throw WFKError.importTooLarge(limitBytes: WFKConstants.maxNativeFaceBytes, actualBytes: Int(incomingSize))
        }
        try ensureCapacity(additionalBytes: incomingSize)
        let name = "incoming-\(UUID().uuidString.lowercased())" + (ext.isEmpty ? "" : ".\(ext)")
        let destination = incomingDirectory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: incomingDirectory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: sourceURL, to: destination)
            return destination
        } catch {
            throw WFKError.importUnreadable
        }
    }

    public func removeIncomingFile(at url: URL) {
        guard WFKStorageManager.isInside(url, directory: incomingDirectory) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    public func writeExportFile(_ data: Data, fileName: String) throws -> URL {
        guard WFKPackageValidator.isSafeFileName(fileName) else { throw WFKError.importUnsafePath }
        let url = exportsDirectory.appendingPathComponent(fileName)
        try writeAtomic(data, to: url)
        return url
    }

    /// Copies a native package into the export folder for sharing. Returns nil
    /// when the source is missing or not a validated package name.
    public func prepareNativeExport(fileName: String, exportName: String) throws -> URL {
        guard let source = nativeTemplateURL(fileName: fileName) else {
            throw WFKError.invalidNativeFacePackage("The watch face package is missing.")
        }
        guard let safeExport = WFKPackageValidator.safeFileName(from: exportName, fallbackExtension: WFKConstants.nativeFaceExtension) else {
            throw WFKError.importUnsafePath
        }
        let exportFileName = (safeExport as NSString).pathExtension.lowercased() == WFKConstants.nativeFaceExtension
            ? safeExport
            : "\(safeExport).\(WFKConstants.nativeFaceExtension)"
        let destination = exportsDirectory.appendingPathComponent(exportFileName)
        let size = WFKStorageManager.directorySize(source)
        try ensureCapacity(additionalBytes: size)
        do {
            try FileManager.default.createDirectory(at: exportsDirectory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
            return destination
        } catch {
            throw WFKError.persistenceFailed("Could not prepare the watch face for sharing.")
        }
    }

    public func removeExportFile(at url: URL) {
        guard WFKStorageManager.isInside(url, directory: exportsDirectory) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Preview cache

    public nonisolated func previewURL(forKey key: String) -> URL {
        previewsDirectory.appendingPathComponent(WFKStorageManager.safeCacheKey(key) + ".jpg")
    }

    @discardableResult
    public func storePreview(_ data: Data, key: String) throws -> String {
        let name = WFKStorageManager.safeCacheKey(key) + ".jpg"
        try writeAtomic(data, to: previewsDirectory.appendingPathComponent(name))
        return name
    }

    public func previewData(forKey key: String) -> Data? {
        try? Data(contentsOf: previewURL(forKey: key))
    }

    public func removePreviews() {
        try? FileManager.default.removeItem(at: previewsDirectory)
        try? FileManager.default.createDirectory(at: previewsDirectory, withIntermediateDirectories: true)
    }

    // MARK: Snapshot

    @discardableResult
    public func saveSharedSnapshot(_ snapshot: WFKSharedSnapshot) -> Bool {
        WFKSharedSnapshotStore.save(snapshot)
    }

    public func loadSharedSnapshot() -> WFKSharedSnapshot {
        WFKSharedSnapshotStore.load()
    }

    // MARK: Maintenance

    /// Bytes used by caches and prepared artwork.
    public func cacheUsage() -> Int64 {
        WFKStorageManager.directorySize(previewsDirectory)
            + WFKStorageManager.directorySize(exportsDirectory)
            + (WFKSharedSnapshotStore.artworkDirectory().map { WFKStorageManager.directorySize($0) } ?? 0)
    }

    /// Clears previews, exports and App Group artwork. Saved designs and their
    /// source artwork are kept. Returns bytes freed (estimated).
    @discardableResult
    public func clearCaches() -> Int64 {
        let before = cacheUsage()
        removePreviews()
        let fm = FileManager.default
        if let exports = try? fm.contentsOfDirectory(at: exportsDirectory, includingPropertiesForKeys: nil) {
            for url in exports { try? fm.removeItem(at: url) }
        }
        WFKSharedSnapshotStore.removeAllArtwork()
        return before
    }
}
