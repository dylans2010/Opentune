import Foundation
import WatchFaceKitCore

/// File-backed App Group snapshot shared by the watch app and the WidgetKit
/// complication extension. Kept free of actor state so the widget extension
/// can read it synchronously inside `placeholder` and `timeline` calls.
public enum WFKSharedSnapshotStore {
    public static let snapshotFileName = "snapshot.json"
    public static let artworkFolderName = "artwork"
    private static let lock = NSLock()

    public static func groupDirectory() -> URL? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WFKConstants.appGroupID) else {
            return nil
        }
        let directory = container.appendingPathComponent(WFKConstants.appGroupFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    public static func snapshotURL() -> URL? {
        groupDirectory()?.appendingPathComponent(snapshotFileName)
    }

    public static func artworkDirectory() -> URL? {
        guard let directory = groupDirectory()?.appendingPathComponent(artworkFolderName, isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    public static func load() -> WFKSharedSnapshot {
        lock.lock()
        defer { lock.unlock() }
        guard let url = snapshotURL(), let data = try? Data(contentsOf: url) else { return .empty }
        guard let snapshot = try? WFKDesignCodec.decoder().decode(WFKSharedSnapshot.self, from: data) else {
            return .empty
        }
        guard snapshot.schemaVersion <= WFKConstants.snapshotSchemaVersion else { return .empty }
        return snapshot
    }

    @discardableResult
    public static func save(_ snapshot: WFKSharedSnapshot) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let url = snapshotURL() else { return false }
        var copy = snapshot
        copy.schemaVersion = WFKConstants.snapshotSchemaVersion
        guard let data = try? WFKDesignCodec.encoder().encode(copy) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Stores prepared watch artwork for the complication extension. File
    /// names are validated so a snapshot can never point outside the folder.
    @discardableResult
    public static func storeArtwork(_ data: Data, fileName: String) -> Bool {
        guard WFKPackageValidator.isSafeFileName(fileName), let directory = artworkDirectory() else { return false }
        let url = directory.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public static func artworkData(fileName: String) -> Data? {
        guard WFKPackageValidator.isSafeFileName(fileName), let directory = artworkDirectory() else { return nil }
        return try? Data(contentsOf: directory.appendingPathComponent(fileName))
    }

    public static func artworkURL(fileName: String) -> URL? {
        guard WFKPackageValidator.isSafeFileName(fileName), let directory = artworkDirectory() else { return nil }
        let url = directory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public static func removeAllArtwork() {
        guard let directory = artworkDirectory() else { return }
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}
