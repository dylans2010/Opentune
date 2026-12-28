import Foundation

/// One capacity reading from a single API. Kept for diagnostics so a wrong
/// value can be traced to the source that produced it.
public struct WSEStorageSample: Sendable, Equatable {
    public var bytes: Int64
    public var source: String

    public init(bytes: Int64, source: String) {
        self.bytes = bytes
        self.source = source
    }
}

/// Result of probing the destination filesystem. `availableBytes == nil`
/// means capacity is unknown — callers must not treat that as zero.
public struct WSEStorageMeasurement: Sendable, Equatable {
    public var availableBytes: Int64?
    public var totalBytes: Int64?
    public var isReliable: Bool
    public var samples: [WSEStorageSample]
    public var measuredAt: Date

    public init(
        availableBytes: Int64?,
        totalBytes: Int64?,
        isReliable: Bool,
        samples: [WSEStorageSample],
        measuredAt: Date = Date()
    ) {
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
        self.isReliable = isReliable
        self.samples = samples
        self.measuredAt = measuredAt
    }
}

public enum WSEStorageDecision: Sendable, Equatable {
    /// The requirement fits within usable capacity.
    case sufficient
    /// Capacity is known and the requirement does not fit.
    case insufficient(needed: Int64, available: Int64)
    /// Capacity could not be determined. Callers should proceed with bounded
    /// file operations and surface real filesystem errors instead of
    /// rejecting up front.
    case unknownCapacity
}

/// Measures free space on the filesystem that will actually receive writes.
///
/// Every reading comes from a public Foundation API:
/// - `FileManager.attributesOfFileSystem` (`statfs`), the authoritative value
///   for what a write on that volume can use.
/// - `URLResourceValues.volumeAvailableCapacity` and
///   `volumeAvailableCapacityForImportantUsage` where the platform provides
///   them.
///
/// A missing or zero reading is reported as *unknown*, never as zero bytes.
/// When sources disagree the `statfs` value wins because it is what the
/// kernel enforces on write.
public final class WSEStorageCapacityManager: @unchecked Sendable {
    public static let shared = WSEStorageCapacityManager()

    /// How long a measurement stays fresh. Capacity changes slowly relative
    /// to a transfer; reusing a recent reading avoids statfs spam per file.
    public var cacheInterval: TimeInterval = 5

    /// Space kept in reserve so Listenify never fills the watch.
    public static let defaultReserveBytes: Int64 = 64_000_000

    private let lock = NSLock()
    private var cached: (measurement: WSEStorageMeasurement, at: Date)?

    private init() {}

    /// Probes the filesystem containing `url` (default: Application Support,
    /// where the Listenify stores live). Home and Application Support sit on
    /// the same volume on every supported platform, so one cached reading
    /// serves all store paths.
    public func measure(capacityOf url: URL? = nil) -> WSEStorageMeasurement {
        let target = url ?? defaultProbeURL()
        lock.lock()
        if let cached, Date().timeIntervalSince(cached.at) < cacheInterval {
            lock.unlock()
            return cached.measurement
        }
        lock.unlock()
        let measurement = freshMeasurement(capacityOf: target)
        lock.lock()
        cached = (measurement, Date())
        lock.unlock()
        return measurement
    }

    /// A directory guaranteed to exist on the destination volume. watchOS has
    /// no `homeDirectoryForCurrentUser`, so Application Support is the probe.
    private func defaultProbeURL() -> URL {
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            return support
        }
        return URL(fileURLWithPath: NSTemporaryDirectory())
    }

    private func freshMeasurement(capacityOf url: URL) -> WSEStorageMeasurement {
        var samples: [WSEStorageSample] = []

        // 1. statfs via attributesOfFileSystem — authoritative for writes.
        var statfsAvailable: Int64?
        var statfsTotal: Int64?
        if let attributes = try? FileManager.default.attributesOfFileSystem(forPath: url.path) {
            if let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value, free > 0 {
                statfsAvailable = free
                samples.append(WSEStorageSample(bytes: free, source: "statfs.systemFreeSize"))
            }
            if let total = (attributes[.systemSize] as? NSNumber)?.int64Value, total > 0 {
                statfsTotal = total
                samples.append(WSEStorageSample(bytes: total, source: "statfs.systemSize"))
            }
        }

        // 2. URL resource values on the same URL.
        var resourceAvailable: Int64?
        var resourceImportant: Int64?
        var resourceTotal: Int64?
        var keys: [URLResourceKey] = [
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey,
        ]
        #if !os(watchOS)
        // volumeAvailableCapacityForImportantUsage does not exist on watchOS.
        keys.append(.volumeAvailableCapacityForImportantUsageKey)
        #endif
        if let values = try? url.resourceValues(forKeys: Set(keys)) {
            if let capacity = values.volumeAvailableCapacity, capacity > 0 {
                resourceAvailable = Int64(capacity)
                samples.append(WSEStorageSample(bytes: Int64(capacity), source: "url.volumeAvailableCapacity"))
            }
            #if !os(watchOS)
            if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
                resourceImportant = Int64(important)
                samples.append(WSEStorageSample(bytes: Int64(important), source: "url.volumeAvailableCapacityForImportantUsage"))
            }
            #endif
            if let total = values.volumeTotalCapacity, total > 0 {
                resourceTotal = Int64(total)
                samples.append(WSEStorageSample(bytes: Int64(total), source: "url.volumeTotalCapacity"))
            }
        }

        // Prefer statfs; it reflects what writes on this volume can actually
        // use. Fall back to the important-usage estimate, then plain capacity.
        let available = statfsAvailable ?? resourceImportant ?? resourceAvailable
        let total = statfsTotal ?? resourceTotal
        let isReliable = (available ?? 0) > 0
        return WSEStorageMeasurement(
            availableBytes: isReliable ? available : nil,
            totalBytes: total,
            isReliable: isReliable,
            samples: samples,
            measuredAt: Date()
        )
    }

    /// Invalidates the cached reading (call after large writes/deletes).
    public func invalidate() {
        lock.lock()
        cached = nil
        lock.unlock()
    }

    /// Decides whether `requiredBytes` can be written at `url`.
    ///
    /// - `reclaimableBytes`: space that will be freed by deleting files that
    ///   are already counted against `available` (e.g. replaced downloads).
    /// - `reserveBytes`: space kept free after the write.
    ///
    /// Unknown capacity returns `.unknownCapacity` — never `.insufficient`.
    public func decide(
        requiredBytes: Int64,
        at url: URL? = nil,
        reclaimableBytes: Int64 = 0,
        reserveBytes: Int64 = WSEStorageCapacityManager.defaultReserveBytes,
        measurement: WSEStorageMeasurement? = nil
    ) -> WSEStorageDecision {
        let measurement = measurement ?? measure(capacityOf: url)
        guard measurement.isReliable, let available = measurement.availableBytes else {
            return .unknownCapacity
        }
        let effective = max(0, available + max(0, reclaimableBytes) - max(0, reserveBytes))
        if requiredBytes <= effective {
            return .sufficient
        }
        return .insufficient(needed: requiredBytes, available: max(0, available))
    }
}
