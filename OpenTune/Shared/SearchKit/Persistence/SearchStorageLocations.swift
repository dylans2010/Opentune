import Foundation
import OpenTuneCore

enum SearchStorageLocations {
    static var persistentDirectory: URL {
        let directory = OpenTuneCacheLocations.authoritativeRoot.appendingPathComponent("SearchKit", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static var cacheDirectory: URL {
        FeatureCacheDirectory.url("SearchKit")
    }

    static var indexDatabaseURL: URL {
        persistentDirectory.appendingPathComponent("index.sqlite", isDirectory: false)
    }

    static var historyFileURL: URL {
        persistentDirectory.appendingPathComponent("history.json", isDirectory: false)
    }

    static func databaseFileURLs(for databaseURL: URL) -> [URL] {
        [databaseURL, URL(fileURLWithPath: databaseURL.path + "-wal"), URL(fileURLWithPath: databaseURL.path + "-shm")]
    }

    static func excludeFromBackup(_ urls: [URL]) {
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            var target = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? target.setResourceValues(values)
        }
    }

    static func removeDatabaseFiles(at databaseURL: URL) {
        for url in databaseFileURLs(for: databaseURL) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func databaseBytes(at databaseURL: URL) -> Int64 {
        databaseFileURLs(for: databaseURL).prefix(2).reduce(into: Int64(0)) { total, url in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            total += (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
    }
}
