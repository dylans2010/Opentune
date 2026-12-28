import Foundation
import OpenTuneCore
import OSLog

/// Keeps a ready-to-transfer compressed library snapshot on the iPhone so the
/// pairing flow never pays encode + compress cost inside the bootstrap path.
///
/// The cache key is a fingerprint of everything that changes the payload:
/// library revision, account scope, protocol/schema versions and compression.
/// Any library mutation bumps the revision, so a stale entry can never be
/// selected; account scope prevents cross-account reuse. The compressed file
/// and a small metadata record persist across launches, so a prepared snapshot
/// survives restarts.
final class WSEPrecomputedSnapshotManager: @unchecked Sendable {
    static let shared = WSEPrecomputedSnapshotManager()

    /// Metadata persisted next to the compressed payload.
    struct WSEPreparedSnapshotMeta: Codable, Sendable, Equatable {
        var fingerprint: String
        var revision: Int64
        var recordCounts: WSERecordCounts
        var compressedSize: Int64
        var uncompressedSize: Int64
        var checksum: String
        var compression: String
        var preparedAt: Date
    }

    private let lock = NSLock()
    private var inFlightFingerprint: String?
    private var hits = 0
    private var misses = 0
    private var failures = 0
    private(set) var lastError: String?
    private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.sync.snapshot")

    let directory: URL

    init(directory: URL = WSEEngineStore().snapshotsURL.appendingPathComponent("precomputed", isDirectory: true)) {
        self.directory = directory
    }

    // MARK: Fingerprint

    /// Everything that changes the compressed payload. Cheap: no encoding.
    func fingerprint(snapshot: WSESongLibrarySnapshot, accountScope: String) -> String {
        let material = [
            String(snapshot.revision),
            accountScope,
            String(WSEConstants.protocolVersion),
            String(WSEConstants.schemaVersion),
            WSECompressionAlgorithm.lzfse.rawValue,
        ].joined(separator: "|")
        return WSESecurity.sha256Hex(material)
    }

    // MARK: Preparation

    /// Ensures a compressed payload exists for this snapshot. Returns
    /// immediately on a cache hit or while an identical build is in flight;
    /// the expensive encode/compress runs detached.
    func prepare(snapshot: WSESongLibrarySnapshot?, accountScope: String) {
        guard let snapshot, snapshot.revision > 0 else { return }
        let fp = fingerprint(snapshot: snapshot, accountScope: accountScope)
        lock.lock()
        if inFlightFingerprint == fp || payload(forFingerprint: fp) != nil {
            lock.unlock()
            return
        }
        inFlightFingerprint = fp
        lock.unlock()

        Task.detached(priority: .utility) { [weak self, directory] in
            self?.build(snapshot: snapshot, accountScope: accountScope, fingerprint: fp, directory: directory)
            self?.finishInFlight()
        }
    }

    private func finishInFlight() {
        lock.lock()
        inFlightFingerprint = nil
        lock.unlock()
    }

    private func build(snapshot: WSESongLibrarySnapshot, accountScope: String, fingerprint fp: String, directory: URL) {
        let started = Date()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let clean = snapshot.normalized()
            let json = try WSECodec.encode(clean)
            guard Int64(json.count) <= WSEConstants.maximumSnapshotBytes else {
                throw WSEError.snapshotTooLarge(Int64(json.count))
            }
            let jsonURL = directory.appendingPathComponent("payload-\(fp).json")
            let compressedURL = directory.appendingPathComponent("payload-\(fp).\(WSECompressionAlgorithm.lzfse.rawValue)")
            let metaURL = directory.appendingPathComponent("payload-\(fp).json.meta")
            try json.write(to: jsonURL, options: .atomic)
            defer { try? FileManager.default.removeItem(at: jsonURL) }
            let sizes = try WSECompression.compressFile(at: jsonURL, to: compressedURL, algorithm: .lzfse)
            let checksum = try WSESecurity.sha256Hex(ofFileAt: compressedURL)
            let meta = WSEPreparedSnapshotMeta(
                fingerprint: fp,
                revision: clean.revision,
                recordCounts: clean.recordCounts,
                compressedSize: sizes.compressedSize,
                uncompressedSize: sizes.uncompressedSize,
                checksum: checksum,
                compression: WSECompressionAlgorithm.lzfse.rawValue,
                preparedAt: Date()
            )
            let metaData = try WSECodec.encode(meta)
            try metaData.write(to: metaURL, options: .atomic)
            cleanupStale(keeping: fp, directory: directory)
            lock.lock()
            misses += 1
            lastError = nil
            lock.unlock()
            logger.debug("precomputed snapshot built in \(String(format: "%.2f", Date().timeIntervalSince(started)))s, \(sizes.compressedSize) bytes")
        } catch {
            lock.lock()
            failures += 1
            lastError = error.localizedDescription
            lock.unlock()
        }
    }

    /// Drops cached payloads that no longer match the current fingerprint.
    func invalidate(keeping fingerprint: String? = nil) {
        lock.lock()
        let keep = fingerprint
        lock.unlock()
        cleanupStale(keeping: keep, directory: directory)
    }

    private func cleanupStale(keeping fingerprint: String?, directory: URL) {
        guard let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in contents {
            let name = url.lastPathComponent
            guard name.hasPrefix("payload-") else { continue }
            if let fingerprint, name.contains(fingerprint) { continue }
            // Keep the in-flight fingerprint's files even before meta lands.
            if let inFlight = currentInFlight(), name.contains(inFlight) { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func currentInFlight() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return inFlightFingerprint
    }

    // MARK: Lookup and materialization

    /// Returns the cached compressed payload when it matches `fingerprint`.
    /// Reads only the small metadata record; the payload is verified lazily.
    func payload(forFingerprint fp: String) -> (meta: WSEPreparedSnapshotMeta, url: URL)? {
        let metaURL = directory.appendingPathComponent("payload-\(fp).json.meta")
        guard let data = try? Data(contentsOf: metaURL),
              let meta = try? WSECodec.decode(WSEPreparedSnapshotMeta.self, from: data),
              meta.fingerprint == fp else { return nil }
        let ext = meta.compression.isEmpty ? WSECompressionAlgorithm.lzfse.rawValue : meta.compression
        let url = directory.appendingPathComponent("payload-\(fp).\(ext)")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return (meta, url)
    }

    /// Materializes a `WSESnapshotBundle` from the cached compressed payload.
    /// Returns nil on a cache miss so the caller falls back to a full build.
    /// Does no compression — only manifest/segment bookkeeping and one file read.
    func materializeBundle(
        snapshot: WSESongLibrarySnapshot,
        accountScope: String,
        sourceDeviceID: String,
        destinationDeviceID: String,
        snapshotID: String,
        capabilityTags: [String]
    ) -> WSESnapshotBundle? {
        let fp = fingerprint(snapshot: snapshot, accountScope: accountScope)
        guard let (meta, url) = payload(forFingerprint: fp),
              let data = try? Data(contentsOf: url),
              Int64(data.count) == meta.compressedSize,
              let compression = WSECompressionAlgorithm(rawValue: meta.compression) else {
            lock.lock()
            misses += 1
            lock.unlock()
            return nil
        }
        lock.lock()
        hits += 1
        lock.unlock()
        return try? WSESnapshotBuilder.buildFromCompressed(
            compressed: data,
            compression: compression,
            uncompressedSize: meta.uncompressedSize,
            baseRevision: meta.revision,
            recordCounts: meta.recordCounts,
            accountScope: accountScope,
            sourceDeviceID: sourceDeviceID,
            destinationDeviceID: destinationDeviceID,
            createdAt: Date(),
            segmentBytes: WSEConstants.snapshotSegmentBytes,
            snapshotID: snapshotID,
            capabilities: capabilityTags
        )
    }

    // MARK: Diagnostics

    var diagnostics: (hits: Int, misses: Int, failures: Int, preparing: Bool, lastError: String?) {
        lock.lock()
        defer { lock.unlock() }
        return (hits, misses, failures, inFlightFingerprint != nil, lastError)
    }
}
