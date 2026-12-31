import Foundation
import Security
import WatchKit

/// Stable per-installation identity on the watch. It reuses the key the old
/// LCW integration wrote so an existing registered relationship still matches.
enum WSEWatchIdentity {
    static let installationIDKey = "lcw.watch.installationID"

    static func installationID() -> String {
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: installationIDKey), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        defaults.set(created, forKey: installationIDKey)
        defaults.set(created, forKey: WSEConstants.installationIDKey)
        return created
    }

    @MainActor
    static func deviceIdentity() -> WSEDeviceIdentity {
        let version = LWCapabilitiesDetector.appVersion()
        let detected = LWCapabilitiesDetector.detect()
        return WSEDeviceIdentity(
            installationID: installationID(),
            deviceName: LWCapabilitiesDetector.deviceName(),
            modelIdentifier: detected.modelIdentifier,
            systemVersion: detected.systemVersion,
            appVersion: version.version,
            buildNumber: version.build,
            role: .watch
        )
    }

    static func capabilities() -> WSECapabilities {
        let available = LWCapabilitiesDetector.availableStorage()
        return WSECapabilities(
            protocolVersion: WSEConstants.protocolVersion,
            schemaVersion: WSEConstants.schemaVersion,
            supportsDeltaSync: true,
            supportsBidirectionalSync: true,
            supportsSnapshotSegments: true,
            supportsArtworkTransfers: true,
            supportsAudioTransfers: true,
            supportsCompression: WSECompressionAlgorithm.allCases,
            maximumSnapshotSegmentBytes: WSEConstants.snapshotSegmentBytes,
            availableStorageBytes: available,
            supportsInlineSnapshots: true
        )
    }
}

/// Watch Keychain helpers. Secrets never touch UserDefaults.
enum WSEWatchKeychain {
    static func set(_ data: Data, account: String, service: String = WSEConstants.keychainService) -> Bool {
        #if targetEnvironment(simulator)
        UserDefaults.standard.set(data, forKey: "wse.sim.keychain.\(service).\(account)")
        return true
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecAttrSynchronizable as String] = false
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        #endif
    }

    static func data(account: String, service: String = WSEConstants.keychainService) -> Data? {
        #if targetEnvironment(simulator)
        return UserDefaults.standard.data(forKey: "wse.sim.keychain.\(service).\(account)")
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
        #endif
    }

    @discardableResult
    static func remove(account: String, service: String = WSEConstants.keychainService) -> Bool {
        #if targetEnvironment(simulator)
        UserDefaults.standard.removeObject(forKey: "wse.sim.keychain.\(service).\(account)")
        return true
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
        #endif
    }

    static var pairingSecret: Data? {
        guard let data = data(account: WSEConstants.keychainPairingSecret), data.count >= 16 else { return nil }
        return data
    }

    static func legacyPairingSecret() -> Data? {
        guard let data = data(account: LCWIdentity.keychainPairingSecretAccount, service: LCWIdentity.keychainService),
              data.count >= 16 else { return nil }
        return data
    }
}

/// Keychain helper kept under the old name for `LWAuthorizationManager`.
enum LWKeychain {
    #if targetEnvironment(simulator)
    private static func simKey(_ service: String, _ account: String) -> String { "wse.sim.keychain.\(service).\(account)" }
    #endif
    enum Access {
        case whenUnlocked
        case afterFirstUnlock

        var attribute: CFString {
            switch self {
            case .whenUnlocked: return kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            case .afterFirstUnlock: return kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            }
        }
    }

    @discardableResult
    static func set(_ data: Data, service: String = LCWIdentity.keychainService, account: String, access: Access = .whenUnlocked) -> Bool {
        #if targetEnvironment(simulator)
        UserDefaults.standard.set(data, forKey: simKey(service, account))
        return true
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = access.attribute
        attributes[kSecAttrSynchronizable as String] = false
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        #endif
    }

    static func data(service: String = LCWIdentity.keychainService, account: String) -> Data? {
        #if targetEnvironment(simulator)
        return UserDefaults.standard.data(forKey: simKey(service, account))
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
        #endif
    }

    @discardableResult
    static func remove(service: String = LCWIdentity.keychainService, account: String) -> Bool {
        #if targetEnvironment(simulator)
        UserDefaults.standard.removeObject(forKey: simKey(service, account))
        return true
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
        #endif
    }
}

/// Stable per-install identity helper kept for existing call sites.
enum LWInstallationIdentity {
    static func currentID() -> String {
        WSEWatchIdentity.installationID()
    }
}

// MARK: - Local wire bodies (identical JSON shape to the iPhone side)

struct WSEHelloBody: Codable, Sendable, Equatable {
    var device: WSEDeviceIdentity
    var capabilities: WSECapabilities
}

struct WSESnapshotRequestBody: Codable, Sendable, Equatable {
    var reason: String
    var full: Bool
}

struct WSEFileOffer: Codable, Sendable, Equatable {
    var transferID: String
    var kind: WSETransferKind
    var itemID: String
    var byteSize: Int64
    var checksum: String?
    var title: String?
    var artist: String?
}

struct WSEDeviceRemovalBody: Codable, Sendable, Equatable {
    var installationID: String
    var removeLocalData: Bool
    var revokedGrantID: String?
}

// MARK: - Watch engine storage

struct WSEWatchSegment: Codable, Sendable, Equatable {
    var index: Int
    var filePath: String
    var manifestData: Data
    var transferID: String
    var byteSize: Int64
}

struct WSEWatchSnapshotProgress: Codable, Sendable, Equatable {
    var snapshotID: String
    var prototype: WSESnapshotManifest
    var received: [Int: WSEWatchSegment]
    var startedAt: Date
    var updatedAt: Date

    var segmentCount: Int { max(1, prototype.segmentCount) }
    var receivedCount: Int { received.count }
    var receivedBytes: Int64 { received.values.reduce(0) { $0 + $1.byteSize } }
    var isComplete: Bool { received.count >= segmentCount }
}

struct WSEWatchAudioDownload: Codable, Sendable, Equatable, Identifiable {
    var itemID: String
    var fileName: String
    var byteSize: Int64
    var checksum: String
    var transferID: String?
    var title: String?
    var artist: String?
    var savedAt: Date

    var id: String { itemID }
}

struct WSEWatchAudioOffer: Codable, Sendable, Equatable, Identifiable {
    var transferID: String
    var itemID: String
    var title: String?
    var artist: String?
    var byteSize: Int64
    var checksum: String?
    var receivedAt: Date

    var id: String { transferID }
}

/// Persistent watch engine state. Decoding is additive so a newer build keeps
/// older data.
struct WSEWatchState: Codable, Sendable, Equatable {
    var schemaVersion: Int = 1
    var credential: WSEPairingCredential?
    var accountScope: String?
    var migratedFromLegacy: Bool = false
    var pairingError: String?
    var syncStatus: WSESyncStatusRecord = WSESyncStatusRecord()
    var localRevision: Int64 = 0
    var importedSnapshotID: String?
    var lastSyncAt: Date?
    var preferences: LCWSyncPreferences = LCWSyncPreferences()
    var logicalClock: Int64 = 0
    var appliedMutations: WSEAppliedMutations = WSEAppliedMutations()
    var tombstones: [String: WSETombstone] = [:]
    var pendingMutations: [WSEChangeRecord] = []
    var snapshotProgress: WSEWatchSnapshotProgress?
    var audioDownloads: [WSEWatchAudioDownload] = []
    var pendingAudioOffers: [WSEWatchAudioOffer] = []
    var hasDismissedSyncScreen: Bool = false
    var lastError: String?
    var retryCount: Int = 0
    var lastLifecycleEvent: String?
    var eventLog: WSEEventLog = WSEEventLog()
    var timings: [WSETimingSample] = []
    var peerDevice: WSEDeviceIdentity?
    var negotiated: WSECapabilities?
    var lastSnapshotAck: WSETransferReceipt?
    var lastSnapshotTransferID: String?
    var faultInjectCorruptNextSnapshot: Bool = false
    var faultInjectDuplicateMutation: Bool = false
    var faultInjectOutdatedRevision: Bool = false
    // Paged bootstrap state (additive).
    var pagedSyncID: String?
    var pagedLastPageIndex: Int?
    var pagedPageCount: Int?
    var pagedSyncIncomplete: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        credential = try c.decodeIfPresent(WSEPairingCredential.self, forKey: .credential)
        accountScope = try c.decodeIfPresent(String.self, forKey: .accountScope)
        migratedFromLegacy = try c.decodeIfPresent(Bool.self, forKey: .migratedFromLegacy) ?? false
        pairingError = try c.decodeIfPresent(String.self, forKey: .pairingError)
        syncStatus = try c.decodeIfPresent(WSESyncStatusRecord.self, forKey: .syncStatus) ?? WSESyncStatusRecord()
        localRevision = try c.decodeIfPresent(Int64.self, forKey: .localRevision) ?? 0
        importedSnapshotID = try c.decodeIfPresent(String.self, forKey: .importedSnapshotID)
        lastSyncAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncAt)
        preferences = try c.decodeIfPresent(LCWSyncPreferences.self, forKey: .preferences) ?? LCWSyncPreferences()
        logicalClock = try c.decodeIfPresent(Int64.self, forKey: .logicalClock) ?? 0
        appliedMutations = try c.decodeIfPresent(WSEAppliedMutations.self, forKey: .appliedMutations) ?? WSEAppliedMutations()
        tombstones = try c.decodeIfPresent([String: WSETombstone].self, forKey: .tombstones) ?? [:]
        pendingMutations = try c.decodeIfPresent([WSEChangeRecord].self, forKey: .pendingMutations) ?? []
        snapshotProgress = try c.decodeIfPresent(WSEWatchSnapshotProgress.self, forKey: .snapshotProgress)
        audioDownloads = try c.decodeIfPresent([WSEWatchAudioDownload].self, forKey: .audioDownloads) ?? []
        pendingAudioOffers = try c.decodeIfPresent([WSEWatchAudioOffer].self, forKey: .pendingAudioOffers) ?? []
        hasDismissedSyncScreen = try c.decodeIfPresent(Bool.self, forKey: .hasDismissedSyncScreen) ?? false
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        retryCount = try c.decodeIfPresent(Int.self, forKey: .retryCount) ?? 0
        lastLifecycleEvent = try c.decodeIfPresent(String.self, forKey: .lastLifecycleEvent)
        eventLog = try c.decodeIfPresent(WSEEventLog.self, forKey: .eventLog) ?? WSEEventLog()
        timings = try c.decodeIfPresent([WSETimingSample].self, forKey: .timings) ?? []
        peerDevice = try c.decodeIfPresent(WSEDeviceIdentity.self, forKey: .peerDevice)
        negotiated = try c.decodeIfPresent(WSECapabilities.self, forKey: .negotiated)
        lastSnapshotAck = try c.decodeIfPresent(WSETransferReceipt.self, forKey: .lastSnapshotAck)
        lastSnapshotTransferID = try c.decodeIfPresent(String.self, forKey: .lastSnapshotTransferID)
        faultInjectCorruptNextSnapshot = try c.decodeIfPresent(Bool.self, forKey: .faultInjectCorruptNextSnapshot) ?? false
        faultInjectDuplicateMutation = try c.decodeIfPresent(Bool.self, forKey: .faultInjectDuplicateMutation) ?? false
        faultInjectOutdatedRevision = try c.decodeIfPresent(Bool.self, forKey: .faultInjectOutdatedRevision) ?? false
        pagedSyncID = try c.decodeIfPresent(String.self, forKey: .pagedSyncID)
        pagedLastPageIndex = try c.decodeIfPresent(Int.self, forKey: .pagedLastPageIndex)
        pagedPageCount = try c.decodeIfPresent(Int.self, forKey: .pagedPageCount)
        pagedSyncIncomplete = try c.decodeIfPresent(Bool.self, forKey: .pagedSyncIncomplete) ?? false
    }
}

/// Where the watch keeps authoritative engine data:
/// `Application Support/OpenTune/WatchSyncEngine/watch/`.
struct WSEWatchStore: Sendable {
    let directory: URL

    init(directory: URL = WSEWatchStore.defaultDirectory()) {
        self.directory = directory
    }

    static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return support
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("WatchSyncEngine", isDirectory: true)
            .appendingPathComponent("watch", isDirectory: true)
    }

    var stateURL: URL { directory.appendingPathComponent("state.json") }
    var libraryURL: URL { directory.appendingPathComponent("library.json") }
    var incomingURL: URL { directory.appendingPathComponent("incoming", isDirectory: true) }
    var audioURL: URL { directory.appendingPathComponent("audio", isDirectory: true) }
    var snapshotsURL: URL { directory.appendingPathComponent("snapshots", isDirectory: true) }
    var transactionDirectory: URL { directory.appendingPathComponent("transactions", isDirectory: true) }

    func prepare() {
        let manager = FileManager.default
        for url in [directory, incomingURL, audioURL, snapshotsURL, transactionDirectory] {
            try? manager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = directory
        try? mutable.setResourceValues(values)
    }

    func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? WSECodec.decode(type, from: data)
    }

    @discardableResult
    func save<T: Encodable>(_ value: T, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try WSECodec.encode(value)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func audioFileURL(fileName: String) -> URL {
        audioURL.appendingPathComponent(fileName, isDirectory: false)
    }

    func audioBytes() -> Int64 {
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(at: audioURL, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return contents.reduce(0) { total, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return total + Int64(size)
        }
    }

    func removeAllAudio() {
        try? FileManager.default.removeItem(at: audioURL)
        try? FileManager.default.createDirectory(at: audioURL, withIntermediateDirectories: true)
    }

    func cleanupIncoming(olderThan date: Date) {
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(at: incomingURL, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for url in contents {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if modified < date {
                try? manager.removeItem(at: url)
            }
        }
    }
}

// MARK: - Incoming file record

/// Sidecar metadata persisted next to every received file before the WCSession
/// delegate returns. It lets processing resume after suspension or termination.
struct WSEIncomingFileRecord: Codable, Sendable, Equatable {
    var filePath: String
    var kind: String?
    var transferID: String?
    var snapshotID: String?
    var segmentIndex: Int?
    var segmentCount: Int?
    var checksum: String?
    var manifestData: Data?
    var itemID: String?
    var sizeBytes: Int64?
    var receivedAt: Date

    init(
        filePath: String,
        kind: String? = nil,
        transferID: String? = nil,
        snapshotID: String? = nil,
        segmentIndex: Int? = nil,
        segmentCount: Int? = nil,
        checksum: String? = nil,
        manifestData: Data? = nil,
        itemID: String? = nil,
        sizeBytes: Int64? = nil,
        receivedAt: Date = Date()
    ) {
        self.filePath = filePath
        self.kind = kind
        self.transferID = transferID
        self.snapshotID = snapshotID
        self.segmentIndex = segmentIndex
        self.segmentCount = segmentCount
        self.checksum = checksum
        self.manifestData = manifestData
        self.itemID = itemID
        self.sizeBytes = sizeBytes
        self.receivedAt = receivedAt
    }
}
