import Foundation
#if canImport(CoreML)
@preconcurrency import CoreML
#endif

/// Locates and compiles the existing on-device Sing Core ML model. It never writes a copy of
/// separated audio; the only files it can touch are the required model package and its compiled cache.
public final class AESingModelManager: @unchecked Sendable {
    private let lock = NSLock()
    private var modelsDirectory: URL?
    private var compiledCache: [String: URL] = [:]
    private var packageCache: [String: URL] = [:]

    public init(modelsDirectory: URL? = nil) {
        self.modelsDirectory = modelsDirectory
    }

    public func configure(modelsDirectory: URL?) {
        lock.withLock {
            if self.modelsDirectory != modelsDirectory {
                self.modelsDirectory = modelsDirectory
                compiledCache.removeAll()
                packageCache.removeAll()
            }
        }
    }

    public var directory: URL? {
        lock.withLock { modelsDirectory }
    }

    public func packageURL(for descriptor: AESingModelDescriptor = .uvrMDXVocFT) -> URL? {
        let fm = FileManager.default
        if let cached = lock.withLock({ packageCache[descriptor.modelID] }),
           fm.fileExists(atPath: cached.path) {
            return cached
        }
        guard let root = directory else { return nil }
        let preferred = root.appendingPathComponent(descriptor.modelID, isDirectory: true)
        for base in [preferred, root] {
            if let direct = firstPackage(in: base, fm: fm) {
                lock.withLock { packageCache[descriptor.modelID] = direct }
                return direct
            }
        }
        return nil
    }

    private func firstPackage(in directory: URL, fm: FileManager) -> URL? {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        let keys: [URLResourceKey] = [.isDirectoryKey]
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return nil
        }
        var packages: [URL] = []
        for case let url as URL in enumerator {
            if url.pathExtension == "mlpackage" {
                if url.deletingLastPathComponent() == directory { return url }
                packages.append(url)
            }
            if url.pathExtension == "mlmodelc" { enumerator.skipDescendants() }
        }
        return packages.sorted { $0.path < $1.path }.first
    }

    public func compiledModelURL(for descriptor: AESingModelDescriptor = .uvrMDXVocFT) -> URL? {
        guard let package = packageURL(for: descriptor) else { return nil }
        return package.deletingLastPathComponent().appendingPathComponent("compiled.mlmodelc", isDirectory: true)
    }

    public func isModelAvailable() -> Bool {
        packageURL() != nil
    }

    /// Returns a compiled model URL, compiling the existing `.mlpackage` on first use.
    public func prepareModel(for descriptor: AESingModelDescriptor = .uvrMDXVocFT) async throws -> URL {
        guard let packageURL = packageURL(for: descriptor), let compiledURL = compiledModelURL(for: descriptor) else {
            throw AESingEngineError.modelNotReady
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: compiledURL.path) {
            lock.withLock { compiledCache[descriptor.modelID] = compiledURL }
            return compiledURL
        }
        let packageMtime = packageContentsMtime(packageURL)
        let compiledMtime = (try? fm.attributesOfItem(atPath: compiledURL.path)[.modificationDate] as? Date) ?? .distantPast
        if fm.fileExists(atPath: compiledURL.path), compiledMtime >= packageMtime {
            lock.withLock { compiledCache[descriptor.modelID] = compiledURL }
            return compiledURL
        }
        #if canImport(CoreML)
        let fresh: URL
        do {
            fresh = try await MLModel.compileModel(at: packageURL)
        } catch {
            throw AESingEngineError.modelNotConfigured("Could not compile the model package: \(error.localizedDescription)")
        }
        try? fm.removeItem(at: compiledURL)
        if (try? fm.moveItem(at: fresh, to: compiledURL)) != nil {
            lock.withLock { compiledCache[descriptor.modelID] = compiledURL }
            return compiledURL
        }
        lock.withLock { compiledCache[descriptor.modelID] = fresh }
        return fresh
        #else
        throw AESingEngineError.unsupportedPlatform
        #endif
    }

    private func packageContentsMtime(_ packageURL: URL) -> Date {
        guard let enumerator = FileManager.default.enumerator(
            at: packageURL, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return .distantPast }
        var newest = Date.distantPast
        for case let url as URL in enumerator {
            if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               date > newest {
                newest = date
            }
        }
        return newest
    }
}
