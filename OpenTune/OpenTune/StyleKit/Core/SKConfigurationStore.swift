import Foundation
import OpenTuneCore

// MARK: - Configuration store
//
// Persists the whole StyleKit document under
// `Application Support/OpenTune/StyleKit/` with atomic writes, a rotating
// backup, corruption detection and a last-known-good snapshot.

struct SKStoreDocument: Codable, Hashable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int = SKStoreDocument.currentSchemaVersion
    var profiles: [SKStyleProfile] = []
    var activeProfileID: String?
    var categoryOverrides = SKCategoryOverrides()
    var bindings = SKStyleBindings()
    var recentProfileIDs: [String] = []
    var automationRules: [SKAutomationRule] = []
    var editorDraft: SKStyleProfile?
    var settings = SKGlobalSettings()
    /// Profile id → base style and the categories that style supplies.
    var inheritances: [String: SKProfileInheritance] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        profiles = try c.decodeIfPresent([SKStyleProfile].self, forKey: .profiles) ?? []
        activeProfileID = try c.decodeIfPresent(String.self, forKey: .activeProfileID)
        categoryOverrides = try c.decodeIfPresent(SKCategoryOverrides.self, forKey: .categoryOverrides) ?? SKCategoryOverrides()
        bindings = try c.decodeIfPresent(SKStyleBindings.self, forKey: .bindings) ?? SKStyleBindings()
        recentProfileIDs = try c.decodeIfPresent([String].self, forKey: .recentProfileIDs) ?? []
        automationRules = try c.decodeIfPresent([SKAutomationRule].self, forKey: .automationRules) ?? []
        editorDraft = try c.decodeIfPresent(SKStyleProfile.self, forKey: .editorDraft)
        settings = try c.decodeIfPresent(SKGlobalSettings.self, forKey: .settings) ?? SKGlobalSettings()
        inheritances = try c.decodeIfPresent([String: SKProfileInheritance].self, forKey: .inheritances) ?? [:]
    }
}

struct SKGlobalSettings: Codable, Hashable, Sendable {
    var adaptiveEnabled = true
    var automationEnabled = true
    var synchronizeStyles = true
    var advancedMode = false
    var reduceEffectsOnLowPower = true
    var previewUsesCurrentSong = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        adaptiveEnabled = try c.decodeIfPresent(Bool.self, forKey: .adaptiveEnabled) ?? true
        automationEnabled = try c.decodeIfPresent(Bool.self, forKey: .automationEnabled) ?? true
        synchronizeStyles = try c.decodeIfPresent(Bool.self, forKey: .synchronizeStyles) ?? true
        advancedMode = try c.decodeIfPresent(Bool.self, forKey: .advancedMode) ?? false
        reduceEffectsOnLowPower = try c.decodeIfPresent(Bool.self, forKey: .reduceEffectsOnLowPower) ?? true
        previewUsesCurrentSong = try c.decodeIfPresent(Bool.self, forKey: .previewUsesCurrentSong) ?? true
    }
}

enum SKStoreError: Error, Sendable {
    case corruptDocument
    case unsupportedVersion(Int)
}

final class SKConfigurationStore: @unchecked Sendable {
    static let shared = SKConfigurationStore()

    private let queue = DispatchQueue(label: "stylekit.store", qos: .userInitiated)
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private init() {}

    // MARK: Locations

    static var rootURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("OpenTune/StyleKit", isDirectory: true)
    }

    static var documentURL: URL { rootURL.appendingPathComponent("stylekit.json") }
    static var backupURL: URL { rootURL.appendingPathComponent("stylekit.backup.json") }
    static var lastKnownGoodURL: URL { rootURL.appendingPathComponent("last-known-good.json") }
    static var fontsURL: URL { rootURL.appendingPathComponent("Fonts", isDirectory: true) }
    static var assetsURL: URL { rootURL.appendingPathComponent("Assets", isDirectory: true) }
    static var cacheURL: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("OpenTune/StyleKit", isDirectory: true)
    }

    func ensureDirectories() {
        let fm = FileManager.default
        for url in [Self.rootURL, Self.fontsURL, Self.assetsURL, Self.cacheURL] {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    // MARK: Load

    /// Loads the document, falling back to the backup and then last-known-good.
    /// Returns nil only when every copy is absent or unrecoverable.
    func load() -> SKStoreDocument? {
        ensureDirectories()
        if let doc = decode(at: Self.documentURL) {
            return doc
        }
        OpenTuneLog.ui.warning("StyleKit: primary document missing or corrupt, trying backup")
        if let doc = decode(at: Self.backupURL) {
            saveSync(doc)
            return doc
        }
        if let doc = decode(at: Self.lastKnownGoodURL) {
            saveSync(doc)
            return doc
        }
        return nil
    }

    /// The last document that was applied without a problem.
    func loadLastKnownGood() -> SKStoreDocument? {
        ensureDirectories()
        return decode(at: Self.lastKnownGoodURL)
    }

    private func decode(at url: URL) -> SKStoreDocument? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let doc = try? decoder.decode(SKStoreDocument.self, from: data) else { return nil }
        guard doc.schemaVersion <= SKStoreDocument.currentSchemaVersion else { return nil }
        return doc
    }

    // MARK: Save (atomic + rotating backup)

    func save(_ document: SKStoreDocument) {
        queue.async { [weak self] in self?.saveSync(document) }
    }

    private func saveSync(_ document: SKStoreDocument) {
        ensureDirectories()
        guard let data = try? encoder.encode(document) else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: Self.documentURL.path) {
            try? fm.removeItem(at: Self.backupURL)
            try? fm.moveItem(at: Self.documentURL, to: Self.backupURL)
        }
        try? data.write(to: Self.documentURL, options: [.atomic, .completeFileProtection])
    }

    /// Called only after a document has been applied without crashing —
    /// becomes the recovery target for `SKRecoveryManager`.
    func markLastKnownGood(_ document: SKStoreDocument) {
        queue.async { [weak self] in
            guard let self, let data = try? self.encoder.encode(document) else { return }
            try? data.write(to: Self.lastKnownGoodURL, options: [.atomic, .completeFileProtection])
        }
    }
}
