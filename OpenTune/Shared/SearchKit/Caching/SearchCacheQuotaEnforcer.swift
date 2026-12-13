import Foundation

/// Size-bounded eviction for cache directories using a high/low water mark:
/// nothing happens until usage exceeds `highWaterBytes`, then the oldest files
/// are removed until usage is back under `lowWaterBytes`. Hysteresis keeps the
/// sweeper from running on every store.
actor SearchCacheQuotaEnforcer {
    struct QuotaReport: Sendable, Hashable {
        var bytesBefore: Int64 = 0
        var bytesAfter: Int64 = 0
        var entriesBefore: Int = 0
        var filesRemoved: Int = 0
        var bytesFreed: Int64 = 0

        var didEvict: Bool { filesRemoved > 0 }
    }

    /// Enforces the quota under `root`. `protectedFileNames` are never
    /// removed (manifests, in-flight shards); they still count toward usage.
    @discardableResult
    func enforce(
        root: URL,
        highWaterBytes: Int64,
        lowWaterBytes: Int64,
        protectedFileNames: Set<String> = []
    ) -> QuotaReport {
        var report = QuotaReport()
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return report }

        var files: [(url: URL, bytes: Int64, modified: Date)] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            files.append((url, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast))
        }

        report.entriesBefore = files.count
        report.bytesBefore = files.reduce(Int64(0)) { $0 + $1.bytes }
        report.bytesAfter = report.bytesBefore
        guard report.bytesBefore > highWaterBytes else { return report }

        var total = report.bytesBefore
        for file in files.sorted(by: { $0.modified < $1.modified }) {
            guard total > lowWaterBytes else { break }
            guard !protectedFileNames.contains(file.url.lastPathComponent) else { continue }
            do {
                try FileManager.default.removeItem(at: file.url)
                total -= file.bytes
                report.filesRemoved += 1
                report.bytesFreed += file.bytes
            } catch {
                continue
            }
        }
        report.bytesAfter = total
        return report
    }
}
