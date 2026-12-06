import Foundation

/// Resolves the on-disk layout for account-scoped cloud caches.
///
/// Everything lives under `Application Support/OpenTune/CloudKit/`, which is
/// authoritative local data (not a disposable cache): the pending-operation
/// queue and restoration checkpoints must survive termination and restart.
public struct CloudPaths: Sendable {
    public let root: URL

    public init(root: URL? = nil, fileManager: FileManager = .default) {
        if let root {
            self.root = root
        } else {
            let support = (try? fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )) ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.root = support
                .appendingPathComponent("OpenTune", isDirectory: true)
                .appendingPathComponent("CloudKit", isDirectory: true)
        }
    }

    public func accountDirectory(_ accountID: OpenTunesUserID) -> URL {
        root.appendingPathComponent(accountID.rawValue, isDirectory: true)
    }

    public func file(_ name: String, in directory: URL) -> URL {
        directory.appendingPathComponent(name, isDirectory: false)
    }

    @discardableResult
    public func ensureDirectory(_ url: URL) throws -> URL {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        } catch {
            throw CloudError.persistence("A local cloud folder could not be created.")
        }
    }

    public func removeAccountDirectory(_ accountID: OpenTunesUserID) {
        try? FileManager.default.removeItem(at: accountDirectory(accountID))
    }
}

/// Atomic, typed JSON persistence used by every local cloud store.
public enum CloudFileStore {
    public static func load<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CloudError.persistence("Local cloud data could not be read.")
        }
        return try CloudCoding.decode(type, from: data)
    }

    public static func save<T: Encodable>(_ value: T, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try CloudCoding.encode(value)
            try data.write(to: url, options: .atomic)
        } catch let error as CloudError {
            throw error
        } catch {
            throw CloudError.persistence("Local cloud data could not be saved.")
        }
    }

    public static func remove(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
