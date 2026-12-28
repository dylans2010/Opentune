import Foundation

/// Atomic replacement of persisted files. Data is staged in the same folder as
/// its destination; commit swaps it in and keeps a backup until the swap is
/// verified, so a crash or failure never leaves a half-written library.
public struct WSETransactionManager: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func stageURL(transactionID: String, fileName: String = "stage") -> URL {
        directory.appendingPathComponent(".wse-\(transactionID)-\(fileName).tmp")
    }

    public func stage(data: Data, transactionID: String) throws -> URL {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = stageURL(transactionID: transactionID)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            throw WSEError.transactionFailed
        }
    }

    public func stageFile(from source: URL, transactionID: String) throws -> URL {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = stageURL(transactionID: transactionID)
            try? FileManager.default.removeItem(at: url)
            if source.deletingLastPathComponent() == directory {
                try FileManager.default.moveItem(at: source, to: url)
            } else {
                try FileManager.default.copyItem(at: source, to: url)
            }
            return url
        } catch {
            throw WSEError.transactionFailed
        }
    }

    /// Replaces `destination` with the staged file. On failure the previous file
    /// is restored and the staged file is removed.
    public func commit(stagedURL: URL, to destination: URL) throws {
        let manager = FileManager.default
        let parent = destination.deletingLastPathComponent()
        let backup = parent.appendingPathComponent(".\(destination.lastPathComponent).bak-\(UUID().uuidString)")
        do {
            try manager.createDirectory(at: parent, withIntermediateDirectories: true)
            let hadPrevious = manager.fileExists(atPath: destination.path)
            if hadPrevious {
                try manager.moveItem(at: destination, to: backup)
            }
            do {
                try manager.moveItem(at: stagedURL, to: destination)
            } catch {
                if hadPrevious {
                    try? manager.moveItem(at: backup, to: destination)
                }
                throw error
            }
            if hadPrevious {
                try? manager.removeItem(at: backup)
            }
        } catch {
            try? manager.removeItem(at: stagedURL)
            throw WSEError.transactionFailed
        }
    }

    public func rollback(stagedURL: URL) {
        try? FileManager.default.removeItem(at: stagedURL)
    }

    /// Removes stale staging and backup files older than `date`.
    public func cleanupOlderThan(_ date: Date) {
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for url in contents {
            let name = url.lastPathComponent
            guard name.hasPrefix(".wse-") || name.contains(".bak-") else { continue }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if modified < date {
                try? manager.removeItem(at: url)
            }
        }
    }
}
