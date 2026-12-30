import Foundation

/// Durable directory layout for one account on one node.
///
/// ```
/// Application Support/OpenTune/WatchReplication/Accounts/<account component>/
///   Audio/       permanent, content-addressed, never purgeable
///   Artwork/
///   Lyrics/
///   Manifests/
///   Database/
///   Staging/     received files awaiting verification (not exposed as audio)
///   Segments/    optional chunk segments
///   Quarantine/  rejected files kept for diagnostics
///   Journals/    incoming-file crash journal
///   Recovery/    recovery scratch
/// ```
///
/// The folder name keeps the existing `Application Support/OpenTune` storage
/// convention, which is retained on purpose by the project's identity rules.
public struct WLREFilesystemLayout: Sendable {
    public let accountRoot: URL
    public let persistenceRoot: URL

    public init(persistenceRoot: URL, accountID: String) {
        self.persistenceRoot = persistenceRoot
        let component = WLREIdentifierValidator.sanitizedComponent(accountID)
        self.accountRoot = persistenceRoot.appendingPathComponent(component, isDirectory: true)
    }

    public static func defaultPersistenceRoot() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return support
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("WatchReplication", isDirectory: true)
            .appendingPathComponent("Accounts", isDirectory: true)
    }

    public static func defaultLayout(accountID: String) -> WLREFilesystemLayout {
        WLREFilesystemLayout(persistenceRoot: defaultPersistenceRoot(), accountID: accountID)
    }

    public var audio: URL { accountRoot.appendingPathComponent("Audio", isDirectory: true) }
    public var artwork: URL { accountRoot.appendingPathComponent("Artwork", isDirectory: true) }
    public var lyrics: URL { accountRoot.appendingPathComponent("Lyrics", isDirectory: true) }
    public var manifests: URL { accountRoot.appendingPathComponent("Manifests", isDirectory: true) }
    public var database: URL { accountRoot.appendingPathComponent("Database", isDirectory: true) }
    public var staging: URL { accountRoot.appendingPathComponent("Staging", isDirectory: true) }
    public var segments: URL { accountRoot.appendingPathComponent("Segments", isDirectory: true) }
    public var quarantine: URL { accountRoot.appendingPathComponent("Quarantine", isDirectory: true) }
    public var journals: URL { accountRoot.appendingPathComponent("Journals", isDirectory: true) }
    public var recovery: URL { accountRoot.appendingPathComponent("Recovery", isDirectory: true) }

    public var databaseURL: URL { database.appendingPathComponent("replication.sqlite") }

    public var allDirectories: [URL] {
        [accountRoot, audio, artwork, lyrics, manifests, database, staging, segments, quarantine, journals, recovery]
    }

    /// Creates the directories and marks the account root as excluded from
    /// backups. Permanent audio lives here, not in a purgeable cache folder.
    public func prepare() throws {
        let manager = FileManager.default
        for url in allDirectories {
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = accountRoot
        try? mutable.setResourceValues(values)
    }

    /// Content-addressed permanent file name. The digest decides the name, so
    /// identical verified content is stored once even when several logical
    /// tracks reference it.
    public static func audioFileName(sha256: String, format: String) -> String {
        let ext = WLREEnvelopeCodec.sanitizedExtension(format)
        return "\(WLREIdentifierValidator.sanitizedComponent(sha256)).\(ext)"
    }

    public func audioURL(sha256: String, format: String) -> URL {
        audio.appendingPathComponent(Self.audioFileName(sha256: sha256, format: format))
    }

    /// Directory sizes are measured on demand. Missing directories count as 0.
    public static func directoryBytes(_ url: URL) -> Int64 {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            total = WLREStorageMath.addingClamped(total, Int64(values?.fileSize ?? 0))
        }
        return total
    }

    public func fileBytes(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true else { return 0 }
        return Int64(values?.fileSize ?? 0)
    }
}

/// Sidecar written next to every received temporary file before the
/// WatchConnectivity delegate returns. It identifies the staged file later,
/// even if the process dies before the database row is committed.
public struct WLREIncomingJournalEntry: Codable, Sendable, Equatable {
    public var operationID: UUID
    public var receivedAt: Date
    public var payloadKind: String
    public var accountID: String
    public var targetDeviceID: String
    public var manifestID: UUID?
    public var pageIndex: Int?
    public var assetID: String?
    public var assetVersion: String?
    public var expectedByteCount: Int64?
    public var sha256: String?
    public var stagedFileName: String
    public var fileExtension: String

    public init(
        operationID: UUID,
        receivedAt: Date = Date(),
        payloadKind: String,
        accountID: String,
        targetDeviceID: String,
        manifestID: UUID? = nil,
        pageIndex: Int? = nil,
        assetID: String? = nil,
        assetVersion: String? = nil,
        expectedByteCount: Int64? = nil,
        sha256: String? = nil,
        stagedFileName: String,
        fileExtension: String
    ) {
        self.operationID = operationID
        self.receivedAt = receivedAt
        self.payloadKind = payloadKind
        self.accountID = accountID
        self.targetDeviceID = targetDeviceID
        self.manifestID = manifestID
        self.pageIndex = pageIndex
        self.assetID = assetID
        self.assetVersion = assetVersion
        self.expectedByteCount = expectedByteCount
        self.sha256 = sha256
        self.stagedFileName = stagedFileName
        self.fileExtension = fileExtension
    }

    public var stageKind: WLREMessageKind? { WLREMessageKind(rawValue: payloadKind) }
}

/// Synchronous staging used inside the nonisolated delivery callback.
///
/// Thread-safe and deliberately minimal: move the temporary URL into durable
/// application storage, then write a tiny JSON sidecar. No hashing, no database
/// work and no async hop happens before the file is safe.
public final class WLREIncomingStager: @unchecked Sendable {
    public static let shared = WLREIncomingStager()

    private let lock = NSLock()
    private var directory: URL?

    private init() {}

    public func configure(stagingDirectory: URL) {
        lock.lock()
        directory = stagingDirectory
        lock.unlock()
        try? FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
    }

    public func currentDirectory() -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return directory
    }

    /// Moves `sourceURL` into the staging directory and writes the journal
    /// sidecar. Returns nil only when neither a move nor a copy succeeded.
    public func stageSynchronously(sourceURL: URL, envelopeData: Data?) -> (journal: WLREIncomingJournalEntry, fileURL: URL, journalURL: URL)? {
        guard let directory = currentDirectory() else { return nil }
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        var envelope: WLRETransportEnvelope?
        if let envelopeData {
            envelope = try? WLREEnvelopeCodec.decode(envelopeData)
        }
        let operationID = envelope?.operationID ?? UUID()
        let extensionFromSource = sourceURL.pathExtension
        let ext = WLREEnvelopeCodec.sanitizedExtension(extensionFromSource.isEmpty ? "bin" : extensionFromSource)
        let stagedName = "\(operationID.uuidString).\(ext)"
        let stagedURL = directory.appendingPathComponent(stagedName)
        do {
            try? manager.removeItem(at: stagedURL)
            do {
                try manager.moveItem(at: sourceURL, to: stagedURL)
            } catch {
                try manager.copyItem(at: sourceURL, to: stagedURL)
            }
        } catch {
            return nil
        }
        let journal = WLREIncomingJournalEntry(
            operationID: operationID,
            payloadKind: envelope?.payloadKind ?? "",
            accountID: envelope?.accountID ?? "",
            targetDeviceID: envelope?.targetDeviceID ?? "",
            manifestID: envelope?.manifestID,
            pageIndex: envelope?.pageIndex,
            assetID: envelope?.assetID,
            assetVersion: envelope?.assetVersion,
            expectedByteCount: envelope?.expectedByteCount,
            sha256: envelope?.sha256,
            stagedFileName: stagedName,
            fileExtension: ext
        )
        let journalURL = directory.appendingPathComponent("\(operationID.uuidString).journal.json")
        if let data = try? WLRECodec.encode(journal) {
            try? data.write(to: journalURL, options: .atomic)
        }
        return (journal, stagedURL, journalURL)
    }

    /// Reads every sidecar whose staged file still exists. Sidecars with a
    /// missing file are reported so recovery can remove them.
    public func pendingJournalEntries() -> (valid: [WLREIncomingJournalEntry], orphanSidecars: [URL]) {
        guard let directory = currentDirectory() else { return ([], []) }
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return ([], []) }
        var valid: [WLREIncomingJournalEntry] = []
        var orphans: [URL] = []
        for url in contents where url.lastPathComponent.hasSuffix(".journal.json") {
            guard let data = try? Data(contentsOf: url), let entry = try? WLRECodec.decode(WLREIncomingJournalEntry.self, from: data) else {
                orphans.append(url)
                continue
            }
            let staged = directory.appendingPathComponent(entry.stagedFileName)
            if manager.fileExists(atPath: staged.path) {
                valid.append(entry)
            } else {
                orphans.append(url)
            }
        }
        return (valid.sorted { $0.receivedAt < $1.receivedAt }, orphans)
    }

    /// Reads one sidecar by operation identifier. Used by recovery when the
    /// staged file exists but the database row does not.
    public func journalEntry(operationID: UUID) -> WLREIncomingJournalEntry? {
        guard let directory = currentDirectory() else { return nil }
        let url = directory.appendingPathComponent("\(operationID.uuidString).journal.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? WLRECodec.decode(WLREIncomingJournalEntry.self, from: data)
    }

    public func removeStagedFile(named name: String) {
        guard let directory = currentDirectory() else { return }
        let safe = WLREIdentifierValidator.sanitizedComponent(name)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(safe))
        let journalName = (name as NSString).deletingPathExtension + ".journal.json"
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(journalName))
    }

    public func removeJournal(operationID: UUID) {
        guard let directory = currentDirectory() else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(operationID.uuidString).journal.json"))
    }

    /// Files in the staging directory that have no sidecar at all. These are
    /// crashes immediately after the move and before the journal write.
    public func filesWithoutJournal() -> [URL] {
        guard let directory = currentDirectory() else { return [] }
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        let journalBaseNames = Set(contents.filter { $0.lastPathComponent.hasSuffix(".journal.json") }.map { $0.lastPathComponent.replacingOccurrences(of: ".journal.json", with: "") })
        return contents.filter { url in
            let name = url.lastPathComponent
            if name.hasSuffix(".journal.json") { return false }
            let base = (name as NSString).deletingPathExtension
            return !journalBaseNames.contains(name) && !journalBaseNames.contains(base)
        }
    }
}
