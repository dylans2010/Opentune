import Foundation

/// On-disk truth for the watch: the manifest it really holds, the files it
/// really stored, and the job it can resume. Everything is scoped to one
/// account so switching accounts can never expose another user's music.
@MainActor
final class LWSyncJobStore {
    static let shared = LWSyncJobStore()

    private let manager = FileManager.default
    private var cachedRoot: URL?

    /// Application Support/OpenTune/Watch — the same storage family the app
    /// uses, so the folder name stays stable.
    private func rootDirectory() -> URL? {
        if let cachedRoot { return cachedRoot }
        guard let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let root = support
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("Watch", isDirectory: true)
        do {
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        cachedRoot = root
        return root
    }

    func accountDirectory(scope: String?) -> URL? {
        guard let root = rootDirectory() else { return nil }
        let token = (scope?.isEmpty == false ? scope! : "local")
        let safeToken = token.replacingOccurrences(of: "/", with: "_")
        let directory = root.appendingPathComponent(safeToken, isDirectory: true)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        return directory
    }

    func downloadDirectory(scope: String?) -> URL? {
        guard let account = accountDirectory(scope: scope) else { return nil }
        let directory = account.appendingPathComponent("downloads", isDirectory: true)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        return directory
    }

    private func manifestURL(scope: String?) -> URL? {
        accountDirectory(scope: scope)?.appendingPathComponent("manifest.json")
    }

    private func jobURL(scope: String?) -> URL? {
        accountDirectory(scope: scope)?.appendingPathComponent("sync-job.json")
    }

    // MARK: Manifest

    func loadManifest(scope: String?) -> [LCWManifestEntry] {
        guard let url = manifestURL(scope: scope),
              let data = try? Data(contentsOf: url),
              let entries = try? LCWCodec.decode([LCWManifestEntry].self, from: data) else {
            return []
        }
        return entries
    }

    func saveManifest(_ entries: [LCWManifestEntry], scope: String?) {
        guard let url = manifestURL(scope: scope),
              let data = try? LCWCodec.encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func updateEntry(_ entry: LCWManifestEntry, scope: String?) {
        var entries = loadManifest(scope: scope)
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        saveManifest(entries, scope: scope)
    }

    func removeEntry(id: String, scope: String?) {
        var entries = loadManifest(scope: scope)
        entries.removeAll { $0.id == id }
        saveManifest(entries, scope: scope)
    }

    // MARK: Job

    func loadJob(scope: String?) -> LCWSyncJob? {
        guard let url = jobURL(scope: scope),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? LCWCodec.decode(LCWSyncJob.self, from: data)
    }

    func saveJob(_ job: LCWSyncJob, scope: String?) {
        guard let url = jobURL(scope: scope),
              let data = try? LCWCodec.encode(job) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func clearJob(scope: String?) {
        guard let url = jobURL(scope: scope) else { return }
        try? manager.removeItem(at: url)
    }

    // MARK: Files

    func fileURL(for entry: LCWManifestEntry, scope: String?) -> URL? {
        guard LWTransferVerifier.isSafeContentID(entry.contentID),
              let directory = downloadDirectory(scope: scope) else { return nil }
        guard let contents = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return nil
        }
        let prefix = "\(entry.kind.rawValue)-\(entry.contentID)."
        return contents.first { $0.lastPathComponent.hasPrefix(prefix) }
    }

    func store(
        verified: LWVerifiedAsset,
        entry: LCWManifestEntry,
        scope: String?
    ) throws -> URL {
        guard let directory = downloadDirectory(scope: scope) else {
            throw LWTransferVerificationError.storageUnavailable
        }
        return try LWTransferVerifier.place(verified, entry: entry, destinationDirectory: directory)
    }

    func removeFile(for entry: LCWManifestEntry, scope: String?) {
        guard let url = fileURL(for: entry, scope: scope) else { return }
        try? manager.removeItem(at: url)
    }

    /// Checksums of stored audio, so a duplicate file is never kept twice.
    func knownAudioChecksums(scope: String?) -> [String: String] {
        var result: [String: String] = [:]
        for entry in loadManifest(scope: scope) where entry.kind == .audio && entry.state == .complete {
            guard let url = fileURL(for: entry, scope: scope),
                  let checksum = try? LWTransferVerifier.sha256(of: url) else { continue }
            result[checksum] = entry.id
        }
        return result
    }

    func bytesUsed(kind: LCWAssetKind, scope: String?) -> Int64 {
        loadManifest(scope: scope)
            .filter { $0.kind == kind && $0.state == .complete }
            .reduce(0) { total, entry in
                guard let url = fileURL(for: entry, scope: scope),
                      let size = LWTransferVerifier.fileSize(at: url) else { return total }
                return total + size
            }
    }

    func metadataBytes(scope: String?) -> Int64 {
        guard let account = accountDirectory(scope: scope) else { return 0 }
        var total: Int64 = 0
        for name in ["manifest.json", "sync-job.json"] {
            let url = account.appendingPathComponent(name)
            if let size = LWTransferVerifier.fileSize(at: url) { total += size }
        }
        return total
    }

    /// Artwork entries oldest first, used for cache eviction before audio is
    /// refused.
    func evictableArtwork(scope: String?) -> [LCWManifestEntry] {
        loadManifest(scope: scope)
            .filter { $0.kind == .artwork && $0.state == .complete }
            .sorted { $0.contentRevision < $1.contentRevision }
    }

    func cleanupStagingFiles(scope: String?) {
        guard let directory = downloadDirectory(scope: scope) else { return }
        LWTransferVerifier.removeStagingFiles(in: directory)
    }

    func removeAccountData(scope: String?) {
        guard let directory = accountDirectory(scope: scope) else { return }
        try? manager.removeItem(at: directory)
    }
}
