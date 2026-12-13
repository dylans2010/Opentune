import Foundation

/// Stale-key sweeper for the on-disk cache. File names are opaque hashes, so
/// the schema version lives inside each JSON envelope; the sweeper reads just
/// the version header and deletes anything written under another version or
/// too corrupted to read.
actor SearchCacheVersionSweeper {
    struct Report: Sendable, Hashable {
        var scanned: Int = 0
        var kept: Int = 0
        var removed: Int = 0
        var freedBytes: Int64 = 0
    }

    /// Minimal envelope probe — decodes the version field without touching the
    /// payload, so old payloads that no longer decode still get swept.
    private struct VersionProbe: Decodable {
        var version: Int?
    }

    private let decoder = JSONDecoder()

    /// Sweeps every `SearchDiskCache.Area` directory under `root`; files whose
    /// envelope version differs from `expectedVersion` (or that fail to
    /// decode) are removed.
    @discardableResult
    func sweep(root: URL, expectedVersion: Int = SearchCacheSchema.version) -> Report {
        var report = Report()
        let manager = FileManager.default
        for area in SearchDiskCache.Area.allCases {
            let directory = root.appendingPathComponent(area.rawValue, isDirectory: true)
            guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names where name.hasSuffix(".json") {
                let url = directory.appendingPathComponent(name, isDirectory: false)
                report.scanned += 1
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                let version = (try? Data(contentsOf: url, options: .mappedIfSafe))
                    .flatMap { try? decoder.decode(VersionProbe.self, from: $0) }?.version
                if version == expectedVersion {
                    report.kept += 1
                } else {
                    try? manager.removeItem(at: url)
                    report.removed += 1
                    report.freedBytes += Int64(size)
                }
            }
        }
        return report
    }
}
