import Foundation
import Observation
import OSLog
import Security

/// A watch that completed Listenify application-level setup.
struct LCWRegisteredWatch: Codable, Identifiable, Equatable {
    var id: String
    var installationID: String
    var device: LCWDeviceInfo
    var capabilities: LCWCapabilities?
    var pairingState: LCWPairingState
    var playbackMode: LCWPlaybackMode
    var preferences: LCWSyncPreferences
    var accountScope: String
    var grantID: String?
    var grantExpiresAt: Date?
    var storage: LCWStorageReport?
    var lastSyncAt: Date?
    var syncedItemCount: Int
    var pendingItemCount: Int
    var failedItemCount: Int
    var manifestRevision: Int64
    var registeredAt: Date
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        installationID: String,
        device: LCWDeviceInfo,
        capabilities: LCWCapabilities? = nil,
        pairingState: LCWPairingState = .paired,
        playbackMode: LCWPlaybackMode = .companion,
        preferences: LCWSyncPreferences = LCWSyncPreferences(),
        accountScope: String,
        grantID: String? = nil,
        grantExpiresAt: Date? = nil,
        storage: LCWStorageReport? = nil,
        lastSyncAt: Date? = nil,
        syncedItemCount: Int = 0,
        pendingItemCount: Int = 0,
        failedItemCount: Int = 0,
        manifestRevision: Int64 = 0,
        registeredAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.installationID = installationID
        self.device = device
        self.capabilities = capabilities
        self.pairingState = pairingState
        self.playbackMode = playbackMode
        self.preferences = preferences
        self.accountScope = accountScope
        self.grantID = grantID
        self.grantExpiresAt = grantExpiresAt
        self.storage = storage
        self.lastSyncAt = lastSyncAt
        self.syncedItemCount = syncedItemCount
        self.pendingItemCount = pendingItemCount
        self.failedItemCount = failedItemCount
        self.manifestRevision = manifestRevision
        self.registeredAt = registeredAt
        self.updatedAt = updatedAt
    }

    var isAuthorizationValid: Bool {
        guard let grantExpiresAt else { return false }
        return grantExpiresAt > Date()
    }

    var musicSyncStatus: String {
        if failedItemCount > 0 { return "\(failedItemCount) item(s) failed" }
        if pendingItemCount > 0 { return "\(pendingItemCount) item(s) pending" }
        if syncedItemCount > 0 { return "\(syncedItemCount) item(s) available" }
        return "No music synced yet"
    }
}

/// Persists the registered watch. Only one watch is active at a time; a second
/// watch replaces the record after the user confirms, and the replaced
/// installation is revoked separately.
@MainActor
@Observable
final class LCWDeviceRegistry {
    static let shared = LCWDeviceRegistry()

    private(set) var watch: LCWRegisteredWatch?
    private(set) var lastError: String?

    @ObservationIgnored private let logger = Logger(subsystem: "com.opentune.ios", category: "watch.registry")

    private init() {
        watch = Self.load()
    }

    var hasRegisteredWatch: Bool { watch != nil }

    var isConnectionLost: Bool {
        guard let watch else { return false }
        return watch.pairingState == .disconnected
    }

    func register(_ record: LCWRegisteredWatch) {
        watch = record
        persist()
    }

    func update(_ mutate: (inout LCWRegisteredWatch) -> Void) {
        guard var copy = watch else { return }
        mutate(&copy)
        copy.updatedAt = Date()
        watch = copy
        persist()
    }

    func setConnection(_ state: LCWPairingState) {
        guard let watch else { return }
        // A temporary disconnection never removes the watch.
        guard watch.pairingState != state else { return }
        update { $0.pairingState = state }
    }

    func remove() {
        watch = nil
        try? FileManager.default.removeItem(at: Self.storageURL)
    }

    // MARK: Persistence

    private static var directory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = support.appendingPathComponent("OpenTune/WatchConnect", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var storageURL: URL {
        directory.appendingPathComponent("device.json")
    }

    private static func load() -> LCWRegisteredWatch? {
        guard let data = try? Data(contentsOf: storageURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(LCWRegisteredWatch.self, from: data)
    }

    private func persist() {
        guard let watch else {
            try? FileManager.default.removeItem(at: Self.storageURL)
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(watch)
            try data.write(to: Self.storageURL, options: .atomic)
        } catch {
            lastError = error.localizedDescription
            logger.error("failed to persist watch record: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Per-install salt used to hash the Listenify account id before it is given to
/// the watch. Stored in the Keychain, never in UserDefaults or a file.
enum LCWAccountSalt {
    private static let account = "lcw.account.salt"

    static func salt() -> String {
        if let existing = KeychainValue.string(for: account), !existing.isEmpty {
            return existing
        }
        let created = LCWSecurity.randomHex(byteCount: 24)
        KeychainValue.set(created, for: account)
        return created
    }

    static func reset() {
        KeychainValue.remove(account)
    }
}

/// Minimal Keychain wrapper for the watch integration's own items.
enum KeychainValue {
    static func set(_ value: String, for account: String) {
        guard let data = value.data(using: .utf8) else { return }
        #if targetEnvironment(simulator)
        UserDefaults.standard.set(data, forKey: "wse.sim.keychain.\(LCWIdentity.keychainService).\(account)")
        return
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: LCWIdentity.keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
        #endif
    }

    static func string(for account: String) -> String? {
        #if targetEnvironment(simulator)
        guard let data = UserDefaults.standard.data(forKey: "wse.sim.keychain.\(LCWIdentity.keychainService).\(account)") else { return nil }
        return String(data: data, encoding: .utf8)
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: LCWIdentity.keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
        #endif
    }

    static func remove(_ account: String) {
        #if targetEnvironment(simulator)
        UserDefaults.standard.removeObject(forKey: "wse.sim.keychain.\(LCWIdentity.keychainService).\(account)")
        return
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: LCWIdentity.keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }
}
