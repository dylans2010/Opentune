import Foundation
import OSLog
import Security
import UIKit

/// Keychain and identity helpers for the iPhone side of WatchSyncEngine.
enum WSEKeychain {
    private static let lock = NSLock()

    /// Stable per-install id. Reuses the id the previous LCW integration wrote
    /// so an existing watch relationship still matches.
    static var installationID: String {
        lock.lock()
        defer { lock.unlock() }
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: "lcw.watch.installationID"), !existing.isEmpty {
            if defaults.string(forKey: WSEConstants.installationIDKey) != existing {
                defaults.set(existing, forKey: WSEConstants.installationIDKey)
            }
            return existing
        }
        if let existing = defaults.string(forKey: WSEConstants.installationIDKey), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        defaults.set(created, forKey: WSEConstants.installationIDKey)
        return created
    }

    @discardableResult
    static func setData(_ data: Data, account: String, service: String = WSEConstants.keychainService) -> Bool {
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

    static var hasPairingSecret: Bool {
        (data(account: WSEConstants.keychainPairingSecret)?.count ?? 0) >= 16
    }

    static func pairingSecret() -> Data? {
        data(account: WSEConstants.keychainPairingSecret)
    }
}

/// Device facts sent with envelopes. Only values the app can read.
enum WSELocalDevice {
    @MainActor
    static func identity(role: WSEDeviceRole) -> WSEDeviceIdentity {
        let info = Bundle.main.infoDictionary
        return WSEDeviceIdentity(
            installationID: WSEKeychain.installationID,
            deviceName: UIDevice.current.name,
            modelIdentifier: UIDevice.current.model,
            systemVersion: UIDevice.current.systemVersion,
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "",
            buildNumber: info?["CFBundleVersion"] as? String ?? "",
            role: role
        )
    }

    static func capabilities() -> WSECapabilities {
        let measurement = WSEStorageCapacityManager.shared.measure(
            capacityOf: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        )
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
            availableStorageBytes: measurement.availableBytes ?? 0,
            supportsInlineSnapshots: true
        )
    }
}

/// Engine files on the iPhone. Authoritative data lives under
/// `Application Support/OpenTune/WatchSyncEngine`; artwork cache is disposable.
struct WSEEngineStore: Sendable {
    let directory: URL
    let logger = Logger(subsystem: "com.opentune.ios", category: "watch.sync.store")

    init(directory: URL = WSEEngineStore.defaultDirectory()) {
        self.directory = directory
    }

    static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return support
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("WatchSyncEngine", isDirectory: true)
            .appendingPathComponent("iphone", isDirectory: true)
    }

    var pairingURL: URL { directory.appendingPathComponent("pairing.json") }
    var stateURL: URL { directory.appendingPathComponent("state.json") }
    var libraryURL: URL { directory.appendingPathComponent("library.json") }
    var inboxURL: URL { directory.appendingPathComponent("inbox", isDirectory: true) }
    var snapshotsURL: URL { directory.appendingPathComponent("snapshots", isDirectory: true) }

    func prepare() {
        let manager = FileManager.default
        for url in [directory, inboxURL, snapshotsURL] {
            try? manager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    func snapshotDirectory(snapshotID: String) -> URL {
        snapshotsURL.appendingPathComponent(snapshotID, isDirectory: true)
    }

    func segmentURL(snapshotID: String, index: Int) -> URL {
        snapshotDirectory(snapshotID: snapshotID).appendingPathComponent("segment-\(index).bin")
    }

    func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try WSECodec.decode(type, from: data)
        } catch {
            logger.error("failed to decode \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    @discardableResult
    func save<T: Encodable>(_ value: T, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try WSECodec.encode(value)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            logger.error("failed to write \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func removeSnapshotFiles(snapshotID: String) {
        try? FileManager.default.removeItem(at: snapshotDirectory(snapshotID: snapshotID))
    }

    /// Removes old snapshot folders left behind by acknowledged transfers.
    func cleanupSnapshots(keeping snapshotIDs: Set<String>, olderThan date: Date) {
        let manager = FileManager.default
        guard let contents = try? manager.contentsOfDirectory(at: snapshotsURL, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for url in contents where !snapshotIDs.contains(url.lastPathComponent) {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if modified < date {
                try? manager.removeItem(at: url)
            }
        }
    }
}

// MARK: - Persisted records

/// Non-secret persistent pairing record. The shared secret stays in Keychain.
struct WSEPairingRecord: Codable, Sendable, Equatable {
    var schemaVersion: Int = 1
    var credential: WSEPairingCredential?
    var accountScope: String?
    var lastPairingError: String?
    var migratedFromLegacy: Bool = false

    init(
        schemaVersion: Int = 1,
        credential: WSEPairingCredential? = nil,
        accountScope: String? = nil,
        lastPairingError: String? = nil,
        migratedFromLegacy: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.credential = credential
        self.accountScope = accountScope
        self.lastPairingError = lastPairingError
        self.migratedFromLegacy = migratedFromLegacy
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        credential = try container.decodeIfPresent(WSEPairingCredential.self, forKey: .credential)
        accountScope = try container.decodeIfPresent(String.self, forKey: .accountScope)
        lastPairingError = try container.decodeIfPresent(String.self, forKey: .lastPairingError)
        migratedFromLegacy = try container.decodeIfPresent(Bool.self, forKey: .migratedFromLegacy) ?? false
    }
}

/// Persistent engine state. Additive decoding so a newer build never loses data.
struct WSEPersistedState: Codable, Sendable, Equatable {
    var schemaVersion: Int = 1
    var syncStatus: WSESyncStatusRecord = WSESyncStatusRecord()
    var queue: WSETransferQueue = WSETransferQueue()
    var journal: WSEChangeJournal = WSEChangeJournal()
    var appliedMutations: WSEAppliedMutations = WSEAppliedMutations()
    var tombstones: [String: WSETombstone] = [:]
    var watchState: WSEDeviceState?
    var logicalClock: Int64 = 0
    var preferences: LCWSyncPreferences = LCWSyncPreferences()
    var snapshotCompressedBytes: Int64 = 0
    var eventLog: WSEEventLog = WSEEventLog()
    /// Consecutive failed snapshot imports. Bounds automatic re-bootstrap so
    /// a permanently failing transfer cannot loop forever; reset on success
    /// or an explicit Sync Now.
    var snapshotFailureStreak: Int = 0

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        syncStatus = try container.decodeIfPresent(WSESyncStatusRecord.self, forKey: .syncStatus) ?? WSESyncStatusRecord()
        queue = try container.decodeIfPresent(WSETransferQueue.self, forKey: .queue) ?? WSETransferQueue()
        journal = try container.decodeIfPresent(WSEChangeJournal.self, forKey: .journal) ?? WSEChangeJournal()
        appliedMutations = try container.decodeIfPresent(WSEAppliedMutations.self, forKey: .appliedMutations) ?? WSEAppliedMutations()
        tombstones = try container.decodeIfPresent([String: WSETombstone].self, forKey: .tombstones) ?? [:]
        watchState = try container.decodeIfPresent(WSEDeviceState.self, forKey: .watchState)
        logicalClock = try container.decodeIfPresent(Int64.self, forKey: .logicalClock) ?? 0
        preferences = try container.decodeIfPresent(LCWSyncPreferences.self, forKey: .preferences) ?? LCWSyncPreferences()
        snapshotCompressedBytes = try container.decodeIfPresent(Int64.self, forKey: .snapshotCompressedBytes) ?? 0
        eventLog = try container.decodeIfPresent(WSEEventLog.self, forKey: .eventLog) ?? WSEEventLog()
        snapshotFailureStreak = try container.decodeIfPresent(Int.self, forKey: .snapshotFailureStreak) ?? 0
    }
}

// MARK: - Message bodies used by the iPhone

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

/// Legacy LCW payloads kept for authorization and artwork compatibility.
struct LCWAuthorizationGrant: Codable, Sendable, Equatable {
    var id: String
    var watchInstallationID: String
    var accountScope: String
    var scopes: [String]
    var issuedAt: Date
    var expiresAt: Date
}

struct LCWDeviceRemovalBody: Codable, Sendable, Equatable {
    var installationID: String
    var removeLocalData: Bool
    var revokedGrantID: String?
}

struct LWArtworkTransfer: Codable, Sendable, Equatable {
    var artworkID: String
    var data: Data
    var pixelSize: Int
}
