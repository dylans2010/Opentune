import Foundation
import AEFoundation

/// A content-addressed file store: `<root>/<aa>/<bb>/<sha256>`.
///
/// Writes go to a sibling temp file, are flushed with `synchronizeFile`, then renamed onto the
/// final path. Reads re-hash the bytes and quarantine anything that no longer matches its name.
public actor ContentAddressedStore {
    public let root: URL
    public static let quarantineDirectoryName = "Quarantine"
    public static let temporaryPrefix = ".aepart-"

    public init(root: URL) throws(AEError) {
        self.root = root
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            throw .io("Unable to create the content store at \(root.lastPathComponent).", url: root)
        }
    }

    // MARK: Paths

    public nonisolated func fileURL(for digest: String) -> URL {
        let prefix = String(digest.prefix(2))
        let second = digest.count >= 4 ? String(digest.dropFirst(2).prefix(2)) : "00"
        return root.appendingPathComponent(prefix, isDirectory: true)
            .appendingPathComponent(second, isDirectory: true)
            .appendingPathComponent(digest)
    }

    public func contains(_ digest: String) -> Bool {
        guard Self.isValidDigest(digest) else { return false }
        return FileManager.default.fileExists(atPath: fileURL(for: digest).path)
    }

    // MARK: Writing

    @discardableResult
    public func store(_ data: Data) throws(AEError) -> String {
        let digest = AESHA256.hexDigest(data)
        let destination = fileURL(for: digest)
        if FileManager.default.fileExists(atPath: destination.path) {
            return digest
        }
        try writeAtomically(data, to: destination)
        return digest
    }

    /// Streams a file into the store while hashing, so multi-gigabyte assets never load at once.
    @discardableResult
    public func store(fileAt source: URL) throws(AEError) -> String {
        guard let handle = try? FileHandle(forReadingFrom: source) else {
            throw .io("Unable to read \(source.lastPathComponent) for storage.", url: source)
        }
        defer { try? handle.close() }

        let temporary = try makeTemporaryURL()
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw .io("Unable to create a staging file for the content store.")
        }
        var hasher = SHA256Streaming()
        do {
            let writer = try FileHandle(forWritingTo: temporary)
            defer { try? writer.close() }
            while true {
                let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
                if chunk.isEmpty { break }
                hasher.update([UInt8](chunk), count: chunk.count)
                try writer.write(contentsOf: chunk)
            }
            try writer.synchronize()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .io("Failed while staging a file in the content store.", url: source)
        }

        let digest = AEHex.encode(hasher.finalize())
        let destination = fileURL(for: digest)
        if FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.removeItem(at: temporary)
            return digest
        }
        try promote(temporary, to: destination)
        return digest
    }

    // MARK: Reading

    public func data(for digest: String, verify: Bool = true) throws(AEError) -> Data {
        guard Self.isValidDigest(digest) else {
            throw .invalid("Malformed content digest.")
        }
        let url = fileURL(for: digest)
        guard let data = try? Data(contentsOf: url) else {
            throw AEError(code: .notFound, message: "No content blob for \(digest.prefix(12))…")
        }
        if verify {
            let actual = AESHA256.hexDigest(data)
            guard actual == digest else {
                try quarantine(url, digest: digest)
                throw AEError(
                    code: .integrityFailure,
                    message: "Content blob \(digest.prefix(12))… failed SHA-256 verification."
                )
            }
        }
        return data
    }

    public func fileURLForExistingBlob(_ digest: String) throws(AEError) -> URL {
        guard Self.isValidDigest(digest) else { throw .invalid("Malformed content digest.") }
        let url = fileURL(for: digest)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AEError(code: .notFound, message: "No content blob for \(digest.prefix(12))…")
        }
        return url
    }

    public func byteCount(for digest: String) -> Int64 {
        guard Self.isValidDigest(digest) else { return 0 }
        let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL(for: digest).path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: Removal and maintenance

    public func remove(_ digest: String) throws(AEError) {
        guard Self.isValidDigest(digest) else { throw .invalid("Malformed content digest.") }
        let url = fileURL(for: digest)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            throw .io("Unable to remove content blob \(digest.prefix(12))….", url: url)
        }
    }

    public func totalBytes() -> Int64 {
        Self.directorySize(root)
    }

    public func quarantineContents() -> [URL] {
        let directory = root.appendingPathComponent(Self.quarantineDirectoryName, isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    }

    public func removeQuarantined() {
        let directory = root.appendingPathComponent(Self.quarantineDirectoryName, isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
    }

    /// Deletes orphan `.aepart-*` files left by an interrupted write.
    @discardableResult
    public func removeOrphanedStagingFiles() -> Int {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: nil) else { return 0 }
        var removed = 0
        for case let url as URL in enumerator where url.lastPathComponent.hasPrefix(Self.temporaryPrefix) {
            if (try? manager.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    // MARK: Internals

    private func makeTemporaryURL() throws(AEError) -> URL {
        let name = Self.temporaryPrefix + UUID().uuidString
        return root.appendingPathComponent(name)
    }

    private func writeAtomically(_ data: Data, to destination: URL) throws(AEError) {
        let temporary = try makeTemporaryURL()
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
            throw .io("Unable to create a staging file in the content store.")
        }
        do {
            let handle = try FileHandle(forWritingTo: temporary)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .io("Failed while writing a content blob.")
        }
        try promote(temporary, to: destination)
    }

    private func promote(_ temporary: URL, to destination: URL) throws(AEError) {
        let manager = FileManager.default
        do {
            try manager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: temporary)
                return
            }
            try manager.moveItem(at: temporary, to: destination)
            Self.excludeFromBackup(destination)
        } catch {
            try? manager.removeItem(at: temporary)
            throw .io("Unable to finalize a content blob.", url: destination)
        }
    }

    private func quarantine(_ url: URL, digest: String) throws(AEError) {
        let manager = FileManager.default
        let directory = root.appendingPathComponent(Self.quarantineDirectoryName, isDirectory: true)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent("\(digest)-\(Int(Date().timeIntervalSince1970)).corrupt")
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            try manager.moveItem(at: url, to: destination)
        } catch {
            throw .io("A content blob failed verification and could not be quarantined.")
        }
    }

    private static func excludeFromBackup(_ url: URL) {
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }

    private static func isValidDigest(_ digest: String) -> Bool {
        digest.count == 64 && digest.allSatisfy { character in
            character.isNumber || ("a"..."f").contains(String(character))
        }
    }

    static func directorySize(_ directory: URL) -> Int64 {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { continue }
            total += Int64(values?.fileSize ?? 0)
        }
        return total
    }
}
