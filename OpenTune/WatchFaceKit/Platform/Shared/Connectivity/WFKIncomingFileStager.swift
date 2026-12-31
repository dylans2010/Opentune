import Foundation
import WatchFaceKitCore

/// Synchronously stages an incoming WatchConnectivity file so the delegate
/// callback can return before the system removes its temporary file. The
/// staged file lives in the app's temporary directory only long enough for the
/// main-actor handler to validate and move it into WatchFaceKit storage.
public enum WFKIncomingFileStager {
    public static let folderName = "WFKIncoming"

    public static func stagingDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Copies `sourceURL` (a file) into the staging folder using a safe name
    /// derived from `fileName`. Returns nil if the copy fails.
    public static func stage(sourceURL: URL, transferID: String, fileName: String) -> URL? {
        let fm = FileManager.default
        let directory = stagingDirectory()
        let safeName = WFKPackageValidator.isSafeFileName(fileName)
            ? fileName
            : "incoming-\(UUID().uuidString.lowercased()).bin"
        let prefix = transferID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.prefix(40)
        let unique = UUID().uuidString.prefix(8)
        let destination = directory.appendingPathComponent("\(prefix.isEmpty ? "wfk" : String(prefix))-\(unique)-\(safeName)")
        do {
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.copyItem(at: sourceURL, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    /// Writes raw bytes delivered by the DEBUG simulator link into the staging
    /// folder so simulator runs follow the same path as device runs.
    public static func stage(data: Data, transferID: String, fileName: String) -> URL? {
        let fm = FileManager.default
        let directory = stagingDirectory()
        let safeName = WFKPackageValidator.isSafeFileName(fileName)
            ? fileName
            : "incoming-\(UUID().uuidString.lowercased()).bin"
        let prefix = transferID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.prefix(40)
        let unique = UUID().uuidString.prefix(8)
        let destination = directory.appendingPathComponent("\(prefix.isEmpty ? "wfk" : String(prefix))-\(unique)-\(safeName)")
        do {
            try data.write(to: destination, options: .atomic)
            return destination
        } catch {
            return nil
        }
    }

    /// Removes a staged file. Only files inside the staging folder are touched.
    public static func discard(_ url: URL) {
        let directory = stagingDirectory().standardizedFileURL.path
        guard url.standardizedFileURL.path.hasPrefix(directory + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
