import Foundation
import AEFoundation

// MARK: - Host cache budgets

/// One cache registration reported to the host's global cache manager.
public struct AECacheBudgetReport: Sendable, Codable, Hashable, Identifiable {
    public var name: String
    public var bytes: Int64
    public var quotaBytes: Int64
    public var isProtected: Bool

    public var id: String { name }

    public init(name: String, bytes: Int64, quotaBytes: Int64, isProtected: Bool) {
        self.name = name
        self.bytes = bytes
        self.quotaBytes = quotaBytes
        self.isProtected = isProtected
    }
}

/// Implemented by any subsystem that can shed memory/disk under storage pressure.
public protocol AECachePressureResponder: Sendable {
    func cachePressureChanged(freeBytes: Int64) async
}

/// Registration and budget reporting for the host's global cache manager.
///
/// The SDK owns no global state: the host registers its caches here, forwards pressure, and reads
/// the same numbers the Audio Experience settings screen shows.
public actor AECacheBudgetRegistry {
    private var reports: [String: AECacheBudgetReport] = [:]
    private var responders: [UUID: any AECachePressureResponder] = [:]

    public init() {}

    public func register(_ report: AECacheBudgetReport) {
        reports[report.name] = report
    }

    public func update(name: String, bytes: Int64) {
        guard var report = reports[name] else { return }
        report.bytes = max(0, bytes)
        reports[name] = report
    }

    public func unregister(name: String) {
        reports.removeValue(forKey: name)
    }

    public func snapshot() -> [AECacheBudgetReport] {
        reports.values.sorted { $0.name < $1.name }
    }

    public func addResponder(_ responder: any AECachePressureResponder) -> UUID {
        let id = UUID()
        responders[id] = responder
        return id
    }

    public func removeResponder(_ id: UUID) {
        responders.removeValue(forKey: id)
    }

    public func relayPressure(freeBytes: Int64) async {
        let current = Array(responders.values)
        for responder in current {
            await responder.cachePressureChanged(freeBytes: freeBytes)
        }
    }
}

// MARK: - Device sync manifest

/// Lightweight, copyright-safe state that Device Sync can exchange.
public struct AEDeviceSyncManifest: Sendable, Codable, Hashable {
    public struct Entry: Sendable, Codable, Hashable {
        public var contentSHA256: String
        public var trackID: String
        public var analysisVersion: String
        public var analysisDigest: String
        public var profileState: String
        public var profileDigest: String?
        public var mixRecipeIDs: [String]

        public init(
            contentSHA256: String,
            trackID: String,
            analysisVersion: String,
            analysisDigest: String,
            profileState: String,
            profileDigest: String? = nil,
            mixRecipeIDs: [String] = []
        ) {
            self.contentSHA256 = contentSHA256
            self.trackID = trackID
            self.analysisVersion = analysisVersion
            self.analysisDigest = analysisDigest
            self.profileState = profileState
            self.profileDigest = profileDigest
            self.mixRecipeIDs = mixRecipeIDs
        }
    }

    public var schemaVersion: Int
    public var generatedAt: Date
    public var entries: [Entry]

    public init(schemaVersion: Int = 1, generatedAt: Date = Date(), entries: [Entry]) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.entries = entries
    }

    /// Encodes a deterministic manifest: stable keys, sorted entries, no audio payloads.
    public func encoded() throws(AEError) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        var sorted = self
        sorted.entries.sort { $0.contentSHA256 < $1.contentSHA256 }
        do {
            return try encoder.encode(sorted)
        } catch {
            throw .io("Unable to encode the device sync manifest.")
        }
    }

    public func write(to url: URL) throws(AEError) {
        let data = try encoded()
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".aesync-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: temporary, options: .atomic)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.moveItem(at: temporary, to: url)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .io("Unable to write the device sync manifest.", url: url)
        }
    }

    public static func load(from url: URL) throws(AEError) -> AEDeviceSyncManifest {
        guard let data = try? Data(contentsOf: url) else {
            throw .io("Unable to read the device sync manifest.", url: url)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        do {
            return try decoder.decode(AEDeviceSyncManifest.self, from: data)
        } catch {
            throw AEError(code: .malformedContainer, message: "The device sync manifest is not valid.")
        }
    }
}

/// Builds a sync manifest from catalog rows without exporting any audio.
public struct DeviceSyncMetadataExporter: Sendable {
    public init() {}

    public func manifest(from records: [AECatalogTrackRecord], mixRecipesByTrack: [String: [String]] = [:]) -> AEDeviceSyncManifest {
        let entries = records.map { record in
            AEDeviceSyncManifest.Entry(
                contentSHA256: record.contentSHA256,
                trackID: record.trackID,
                analysisVersion: record.analysisVersion,
                analysisDigest: record.analysisBlob.map(AESHA256.hexDigest) ?? "",
                profileState: record.profileState,
                profileDigest: record.profileBlob.map(AESHA256.hexDigest),
                mixRecipeIDs: mixRecipesByTrack[record.contentSHA256] ?? []
            )
        }
        return AEDeviceSyncManifest(entries: entries)
    }
}
