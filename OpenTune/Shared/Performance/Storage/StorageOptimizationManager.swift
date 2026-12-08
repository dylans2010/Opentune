import Foundation

struct TemporaryCleanupResult: Equatable, Sendable {
    var removedFiles = 0
    var reclaimedBytes: Int64 = 0
}

enum StorageInspector {
    static func availableBytes(at url: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    static func level(availableBytes: Int64?, configuration: PerformanceConfiguration) -> StorageLevel {
        guard let availableBytes else { return .normal }
        if availableBytes <= configuration.criticalStorageBytes { return .critical }
        if availableBytes <= configuration.lowStorageBytes { return .low }
        return .normal
    }

    static func removeAbandonedItems(
        in directory: URL,
        olderThan age: TimeInterval,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) -> TemporaryCleanupResult {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let items = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: []) else {
            return TemporaryCleanupResult()
        }
        let cutoff = now.addingTimeInterval(-age)
        var result = TemporaryCleanupResult()
        for item in items {
            guard !Task.isCancelled else { break }
            guard let newest = newestModification(of: item, keys: keys, fileManager: fileManager), newest < cutoff else { continue }
            let bytes = allocatedBytes(of: item, keys: keys, fileManager: fileManager)
            if (try? fileManager.removeItem(at: item)) != nil {
                result.removedFiles += 1
                result.reclaimedBytes += bytes
            }
        }
        return result
    }

    private static func newestModification(of url: URL, keys: [URLResourceKey], fileManager: FileManager) -> Date? {
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
        var newest = values.contentModificationDate
        guard values.isDirectory == true,
              let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: keys, options: []) else { return newest }
        for case let child as URL in enumerator {
            guard let date = (try? child.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { continue }
            if let current = newest { newest = max(current, date) } else { newest = date }
        }
        return newest
    }

    private static func allocatedBytes(of url: URL, keys: [URLResourceKey], fileManager: FileManager) -> Int64 {
        func size(_ url: URL) -> Int64 {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            return Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
              let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: keys, options: []) else { return size(url) }
        var total: Int64 = 0
        for case let child as URL in enumerator { total += size(child) }
        return total
    }
}

@MainActor
final class StorageOptimizationManager {
    private let coordinator: PerformanceCoordinator
    private let readAvailableBytes: @Sendable () -> Int64?
    private(set) var availableBytes: Int64?
    private(set) var lastCleanup: TemporaryCleanupResult?
    var onLevelChange: (@MainActor (_ level: StorageLevel, _ availableBytes: Int64?) -> Void)?

    init(coordinator: PerformanceCoordinator, readAvailableBytes: @escaping @Sendable () -> Int64? = { StorageInspector.availableBytes() }) {
        self.coordinator = coordinator
        self.readAvailableBytes = readAvailableBytes
    }

    var level: StorageLevel { coordinator.state.storage }

    @discardableResult
    func refresh() async -> StorageLevel {
        let read = readAvailableBytes
        let bytes = await Task.detached(priority: .utility) { read() }.value
        availableBytes = bytes
        let next = StorageInspector.level(availableBytes: bytes, configuration: coordinator.configuration)
        if next != coordinator.state.storage {
            coordinator.update { $0.storage = next }
            onLevelChange?(next, bytes)
        }
        return next
    }

    @discardableResult
    func cleanAbandonedTemporaryFiles(in directory: URL = FileManager.default.temporaryDirectory) async -> TemporaryCleanupResult {
        let age = coordinator.configuration.abandonedTemporaryFileAge
        let result = await Task.detached(priority: .background) {
            StorageInspector.removeAbandonedItems(in: directory, olderThan: age)
        }.value
        lastCleanup = result
        return result
    }
}
