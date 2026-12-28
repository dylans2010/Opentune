import Foundation
import os
import Security

/// One persisted document for the watch app. Decoding is additive so a newer
/// build never loses older data.
struct LWWatchDocument: Codable, Sendable, Equatable {
    static let currentSchema = 1

    var schemaVersion: Int
    var pairing: LCWPairingRecord?
    var preferences: LCWSyncPreferences
    var lastSnapshot: LCWPlaybackSnapshot?
    var lastQueue: LCWQueueSnapshot?
    var manifestEntries: [LCWManifestEntry]
    var libraryTracks: [LCWLibraryTrack]
    var libraryPlaylists: [LCWPlaylistSummary]
    var libraryUpdatedAt: Date?
    var lastSyncAt: Date?

    init(
        schemaVersion: Int = LWWatchDocument.currentSchema,
        pairing: LCWPairingRecord? = nil,
        preferences: LCWSyncPreferences = LCWSyncPreferences(),
        lastSnapshot: LCWPlaybackSnapshot? = nil,
        lastQueue: LCWQueueSnapshot? = nil,
        manifestEntries: [LCWManifestEntry] = [],
        libraryTracks: [LCWLibraryTrack] = [],
        libraryPlaylists: [LCWPlaylistSummary] = [],
        libraryUpdatedAt: Date? = nil,
        lastSyncAt: Date? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.pairing = pairing
        self.preferences = preferences
        self.lastSnapshot = lastSnapshot
        self.lastQueue = lastQueue
        self.manifestEntries = manifestEntries
        self.libraryTracks = libraryTracks
        self.libraryPlaylists = libraryPlaylists
        self.libraryUpdatedAt = libraryUpdatedAt
        self.lastSyncAt = lastSyncAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        pairing = try container.decodeIfPresent(LCWPairingRecord.self, forKey: .pairing)
        preferences = try container.decodeIfPresent(LCWSyncPreferences.self, forKey: .preferences) ?? LCWSyncPreferences()
        lastSnapshot = try container.decodeIfPresent(LCWPlaybackSnapshot.self, forKey: .lastSnapshot)
        lastQueue = try container.decodeIfPresent(LCWQueueSnapshot.self, forKey: .lastQueue)
        manifestEntries = try container.decodeIfPresent([LCWManifestEntry].self, forKey: .manifestEntries) ?? []
        libraryTracks = try container.decodeIfPresent([LCWLibraryTrack].self, forKey: .libraryTracks) ?? []
        libraryPlaylists = try container.decodeIfPresent([LCWPlaylistSummary].self, forKey: .libraryPlaylists) ?? []
        libraryUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .libraryUpdatedAt)
        lastSyncAt = try container.decodeIfPresent(Date.self, forKey: .lastSyncAt)
    }
}

/// Paths and file work. Authoritative data lives in Application Support; cache
/// lives in Caches. Folder names follow the app's existing convention.
struct LWStorage: Sendable {
    private static let logger = Logger(subsystem: "com.opentune.ios.watch", category: "storage")

    let root: URL

    init(root: URL = LWStorage.defaultRoot()) {
        self.root = root
    }

    static func defaultRoot() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return support
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("Watch", isDirectory: true)
    }

    static func cacheRoot() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches", isDirectory: true)
        return caches
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("WatchArtwork", isDirectory: true)
    }

    var documentURL: URL { root.appendingPathComponent("metadata.json") }
    var downloadsURL: URL { root.appendingPathComponent("downloads", isDirectory: true) }
    var artworkURL: URL { root.appendingPathComponent("artwork", isDirectory: true) }
    var importsURL: URL { root.appendingPathComponent("imports", isDirectory: true) }

    func prepare() {
        for url in [root, downloadsURL, artworkURL, importsURL, LWStorage.cacheRoot()] {
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } catch {
                Self.logger.error("Cannot create \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableRoot = root
        try? mutableRoot.setResourceValues(values)
    }

    // MARK: Document

    func loadDocument() -> LWWatchDocument {
        guard let data = try? Data(contentsOf: documentURL) else {
            return LWWatchDocument()
        }
        do {
            return try LCWCodec.decode(LWWatchDocument.self, from: data)
        } catch {
            Self.logger.error("metadata.json could not be read: \(error.localizedDescription, privacy: .public)")
            // Keep the damaged file for diagnostics instead of overwriting it.
            let backup = root.appendingPathComponent("metadata-damaged.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: documentURL, to: backup)
            return LWWatchDocument()
        }
    }

    func saveDocument(_ document: LWWatchDocument) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let data = try LCWCodec.encode(document)
            try data.write(to: documentURL, options: .atomic)
        } catch {
            Self.logger.error("metadata.json could not be written: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Files

    func fileURL(for contentID: String, kind: LCWAssetKind) -> URL {
        let name = LCWSecurity.sha256Hex(contentID)
        let folder = kind == .audio ? downloadsURL : artworkURL
        let ext: String
        switch kind {
        case .audio: ext = "m4a"
        case .artwork: ext = "jpg"
        case .lyrics: ext = "json"
        default: ext = "json"
        }
        return folder.appendingPathComponent(name).appendingPathExtension(ext)
    }

    func hasFile(for contentID: String, kind: LCWAssetKind) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: contentID, kind: kind).path)
    }

    func size(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    func folderSize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            total += Int64(values?.fileSize ?? 0)
        }
        return total
    }

    func removeFile(for contentID: String, kind: LCWAssetKind) {
        try? FileManager.default.removeItem(at: fileURL(for: contentID, kind: kind))
    }

    func removeAllDownloads() {
        try? FileManager.default.removeItem(at: downloadsURL)
        try? FileManager.default.createDirectory(at: downloadsURL, withIntermediateDirectories: true)
    }

    func storageReport(limitBytes: Int64, artworkBytes: Int64) -> LCWStorageReport {
        LCWStorageReport(
            availableBytes: LWCapabilitiesDetector.availableStorage(),
            audioBytes: folderSize(downloadsURL),
            artworkBytes: artworkBytes,
            metadataBytes: size(of: documentURL),
            limitBytes: limitBytes
        )
    }
}
