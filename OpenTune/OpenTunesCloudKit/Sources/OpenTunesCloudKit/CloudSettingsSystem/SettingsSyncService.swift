import Foundation

/// Local settings access used by the sync engine.
public protocol SettingsLocalStore: Sendable {
    func readSettings(for keys: [String]) async -> [String: SettingValue]
    func applySettings(_ values: [String: SettingValue]) async
}

/// Reads and writes the registered keys from `UserDefaults`, which is where
/// the app's `@AppStorage` preferences already live. Device-scoped keys are
/// never read or written by this adapter.
public struct UserDefaultsSettingsStore: SettingsLocalStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let registry: SettingsRegistry
    private let platform: DeviceMetadata.Platform

    public init(
        defaults: UserDefaults = .standard,
        registry: SettingsRegistry = SettingsRegistry(),
        platform: DeviceMetadata.Platform = UserDefaultsSettingsStore.currentPlatform
    ) {
        self.defaults = defaults
        self.registry = registry
        self.platform = platform
    }

    public static var currentPlatform: DeviceMetadata.Platform {
        #if os(macOS)
        return .macOS
        #elseif os(visionOS)
        return .visionOS
        #elseif os(iOS)
        return .iOS
        #else
        return .unknown
        #endif
    }

    public func readSettings(for keys: [String]) async -> [String: SettingValue] {
        var values: [String: SettingValue] = [:]
        for key in keys {
            guard let descriptor = registry.descriptor(for: key), descriptor.scope == .account else { continue }
            let storageKey = descriptor.storageKey(for: platform)
            guard let object = defaults.object(forKey: storageKey) else { continue }
            switch descriptor.type {
            case .string:
                if let value = object as? String { values[key] = .string(value) }
            case .bool:
                if let value = object as? Bool { values[key] = .bool(value) }
            case .int:
                if let value = object as? Int { values[key] = .int(value) }
            case .double:
                if let value = object as? Double { values[key] = .double(value) }
            case .json:
                if let data = object as? Data { values[key] = .json(data) }
            }
        }
        return values
    }

    public func applySettings(_ values: [String: SettingValue]) async {
        for (key, value) in values {
            guard let descriptor = registry.descriptor(for: key),
                  descriptor.scope == .account,
                  descriptor.validation.validate(value) else { continue }
            let storageKey = descriptor.storageKey(for: platform)
            switch value {
            case .string(let text): defaults.set(text, forKey: storageKey)
            case .bool(let flag): defaults.set(flag, forKey: storageKey)
            case .int(let number): defaults.set(number, forKey: storageKey)
            case .double(let number): defaults.set(number, forKey: storageKey)
            case .json(let data): defaults.set(data, forKey: storageKey)
            }
        }
    }
}

/// Synchronizes the settings document with the account.
public actor SettingsSyncService {
    public private(set) var document: SettingsDocument

    private let accountID: OpenTunesUserID
    private let deviceID: DeviceID
    private let platform: DeviceMetadata.Platform
    private let registry: SettingsRegistry
    private let store: any SettingsLocalStore
    private let client: CloudAPIClient
    private let paths: CloudPaths
    private let fileURL: URL
    private let pushedRevisionURL: URL
    private var lastPushedRevision: Int64

    public init(
        accountID: OpenTunesUserID,
        deviceID: DeviceID,
        platform: DeviceMetadata.Platform,
        registry: SettingsRegistry = SettingsRegistry(),
        store: any SettingsLocalStore,
        client: CloudAPIClient,
        paths: CloudPaths = CloudPaths()
    ) {
        self.accountID = accountID
        self.deviceID = deviceID
        self.platform = platform
        self.registry = registry
        self.store = store
        self.client = client
        self.paths = paths
        let directory = paths.accountDirectory(accountID)
        self.fileURL = paths.file("settings.json", in: directory)
        self.pushedRevisionURL = paths.file("settings-pushed.json", in: directory)
        self.document = (try? CloudFileStore.load(SettingsDocument.self, from: fileURL)) ?? SettingsDocument()
        struct Pushed: Codable { var revision: Int64 }
        self.lastPushedRevision = (try? CloudFileStore.load(Pushed.self, from: pushedRevisionURL))??.revision ?? -1
    }

    /// `true` when local edits have not reached the cloud yet. A failed push is
    /// therefore retried instead of being mistaken for a clean document.
    public var hasUnpushedChanges: Bool {
        document.revision.value > lastPushedRevision
    }

    /// Pushes pending local settings if there are any. Safe to call often.
    public func flush() async throws {
        guard hasUnpushedChanges else { return }
        try await push()
    }

    /// Captures local changes into the document (field-level revisions) so
    /// they can be pushed without touching unrelated remote fields.
    public func captureLocalChanges() async throws -> Int {
        let keys = registry.synchronizableKeys(for: platform)
        let local = await store.readSettings(for: keys)
        var changed = 0
        for (key, value) in local where document.values[key] != value {
            guard let descriptor = registry.descriptor(for: key),
                  descriptor.validation.validate(value) else { continue }
            document.setValue(value, for: key, deviceID: deviceID)
            changed += 1
        }
        if changed > 0 {
            try persist()
            try await flush()
        }
        return changed
    }

    /// Downloads the account document, merges it field by field, applies the
    /// merged values locally and pushes the merged result when this device
    /// contributed something.
    @discardableResult
    public func pullAndMerge() async throws -> SettingsDocument {
        let remote = try await fetchRemote()
        let merged = SettingsMergeEngine.merge(local: document, remote: remote)
        let localBefore = document
        document = merged
        try persist()

        let keys = registry.synchronizableKeys(for: platform)
        var valuesToApply: [String: SettingValue] = [:]
        for key in keys where merged.values[key] != nil {
            valuesToApply[key] = merged.values[key]
        }
        await store.applySettings(valuesToApply)

        if merged.values != localBefore.values || merged.tombstones != localBefore.tombstones {
            try await flush()
        }
        return merged
    }

    public func push() async throws {
        var envelope = SettingsMergeEngine.sanitizeForCloud(document, registry: registry, platform: platform)
        envelope.revision = document.revision
        let body = try CloudCoding.encode(envelope)
        let request = CloudAPIRequest(
            method: .post,
            path: CloudAPIRoutes.syncBatch,
            body: try CloudCoding.encode(SyncPushRequest(operations: [
                SyncPushOperation(
                    category: SyncCategory.settings.rawValue,
                    recordID: SyncCategory.settingsRecordID,
                    action: .upsert,
                    payload: body
                )
            ])),
            idempotencyKey: "settings-\(accountID.rawValue)-\(document.revision.value)"
        )
        let response: SyncPushReceipt = try await client.send(request, as: SyncPushReceipt.self)
        if let rejection = response.rejected.first {
            throw CloudError.conflict(rejection.message)
        }
        document.revision = CloudRevision(max(document.revision.value, response.serverRevision.value))
        try persist()
        lastPushedRevision = document.revision.value
        struct Pushed: Codable { var revision: Int64 }
        try? CloudFileStore.save(Pushed(revision: lastPushedRevision), to: pushedRevisionURL)
    }

    /// Handles a settings change delivered by the sync engine.
    public func applyRemoteDocument(_ data: Data) async throws -> Bool {
        let remote = try CloudCoding.decode(SettingsDocument.self, from: data)
        let merged = SettingsMergeEngine.merge(local: document, remote: remote)
        let changed = merged.values != document.values
        document = merged
        try persist()
        if changed {
            var valuesToApply: [String: SettingValue] = [:]
            for key in registry.synchronizableKeys(for: platform) {
                if let value = merged.values[key] { valuesToApply[key] = value }
            }
            await store.applySettings(valuesToApply)
        }
        return changed
    }

    private func fetchRemote() async throws -> SettingsDocument {
        let body = try CloudCoding.encode([
            "category": SyncCategory.settings.rawValue,
            "recordID": SyncCategory.settingsRecordID
        ])
        let request = CloudAPIRequest(method: .post, path: CloudAPIRoutes.accountSnapshot, body: body)
        struct Response: Decodable { var document: SettingsDocument? }
        let response: Response = try await client.send(request, as: Response.self)
        return response.document ?? SettingsDocument()
    }

    private func persist() throws {
        try CloudFileStore.save(document, to: fileURL)
    }
}

/// Stable synchronization category and record identifiers.
public enum SyncCategory: String, Codable, Sendable, CaseIterable {
    case settings
    case library
    case playlist
    case playlistFolder
    case listeningEvents
    case intelligenceSnapshot
    case musicMemory
    case downloadRegistry
    case lyricsPreferences
    case openShareActivity
    case playbackSession

    public static let settingsRecordID = "account-settings"
    public static let libraryRecordID = "library"
    public static let downloadRegistryRecordID = "download-registry"
    public static let lyricsPreferencesRecordID = "lyrics-preferences"
    public static let musicMemoryRecordID = "music-memory"
}
