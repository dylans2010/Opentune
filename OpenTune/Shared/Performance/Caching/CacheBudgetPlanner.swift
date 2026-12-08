import Foundation

enum CacheBudgetPlanner {
    private static let megabyte: Int64 = 1_048_576

    static func budgets(
        capabilities: DeviceCapabilities,
        availableStorageBytes: Int64?,
        storage: StorageLevel,
        scale: Double
    ) -> CacheBudgets {
        let memoryScale = min(1, max(0.25, scale))
        let artworkMemoryBase: Int64
        switch capabilities.tier {
        case .constrained: artworkMemoryBase = 24
        case .standard: artworkMemoryBase = 36
        case .high: artworkMemoryBase = 48
        }
        let artworkMemory = max(8, Int64((Double(artworkMemoryBase) * memoryScale).rounded()))

        let diskScale: Double
        switch storage {
        case .critical:
            diskScale = 0.2
        case .low:
            diskScale = 0.4
        case .normal:
            if let availableStorageBytes, availableStorageBytes < 5_000_000_000 { diskScale = 0.6 } else { diskScale = 1 }
        }
        func disk(_ megabytes: Int64) -> Int64 {
            max(8, Int64((Double(megabytes) * diskScale).rounded())) * megabyte
        }
        return CacheBudgets(
            artworkMemoryBytes: artworkMemory * megabyte,
            artworkDiskBytes: disk(250),
            lyricsDiskBytes: disk(50),
            translationDiskBytes: disk(100),
            recommendationDiskBytes: disk(50),
            temporaryStreamingBytes: disk(250),
            diagnosticsBytes: 10 * megabyte
        )
    }
}
