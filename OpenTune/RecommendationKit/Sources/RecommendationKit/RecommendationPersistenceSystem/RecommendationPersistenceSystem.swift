import Foundation

/// Everything the package persists for one user. Decoding is additive:
/// a missing field keeps its default and a migrated snapshot still
/// loads. `schemaVersion` gates migrations and `checksum` covers the
/// encoded profile and models so a damaged file is quarantined instead
/// of silently loaded.
///
/// The file is **plain text JSON, not encrypted**. It is stored under the
/// application's persistent root, so it is included in the user's normal
/// device and iCloud backups unless the host excludes that directory.
public struct RecommendationLearningSnapshot: Codable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var safeUserScope: String
    public var profile: UserMusicProfile
    public var models: [PersonalizationModel]
    /// Displayed recommendation ids and the outcomes already recorded
    /// for them, so a pre-restart recommendation can still be scored
    /// and training sees them after a relaunch.
    public var feedback: RecommendationFeedbackSystem.State?
    /// The most recent events, bounded, kept so the duplicate guard and
    /// the replay window survive a restart. Encoding an absent window
    /// produces no key, so checksums of existing files are unchanged.
    public var recentEvents: [ListeningEvent]?
    public var savedAt: Date
    /// FNV-1a checksum of the encoded schema version, scope, profile and
    /// models. Absent on schema-v1 files, which are accepted once and
    /// rewritten with a checksum on the next save.
    public var checksum: UInt64?

    public init(
        schemaVersion: Int = RecommendationLearningSnapshot.currentSchemaVersion,
        safeUserScope: String,
        profile: UserMusicProfile,
        models: [PersonalizationModel],
        feedback: RecommendationFeedbackSystem.State? = nil,
        recentEvents: [ListeningEvent]? = nil,
        savedAt: Date = Date(),
        checksum: UInt64? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.safeUserScope = safeUserScope
        self.profile = profile
        self.models = models
        self.feedback = feedback
        self.recentEvents = recentEvents
        self.savedAt = savedAt
        self.checksum = checksum
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        safeUserScope = try container.decodeIfPresent(String.self, forKey: .safeUserScope) ?? "default"
        profile = try container.decodeIfPresent(UserMusicProfile.self, forKey: .profile) ?? UserMusicProfile()
        models = try container.decodeIfPresent([PersonalizationModel].self, forKey: .models) ?? []
        feedback = try container.decodeIfPresent(
            RecommendationFeedbackSystem.State.self,
            forKey: .feedback
        )
        savedAt = try container.decodeIfPresent(Date.self, forKey: .savedAt) ?? .distantPast
        if let raw = try container.decodeIfPresent([ListeningEvent].self, forKey: .recentEvents) {
            recentEvents = raw
        } else {
            recentEvents = nil
        }
        checksum = try container.decodeIfPresent(UInt64.self, forKey: .checksum)
    }
}

/// Persists the learned profile and models atomically under the
/// application's persistent storage root.
///
/// Layout: one file per scope at
/// `RecommendationKit/profiles/<safe scope>/learning.json`. The legacy
/// scope-less `RecommendationKit/learning.json` is only read once, to
/// migrate it into a scope directory, and never written again.
///
/// A file that cannot be decoded, that carries a checksum mismatch, or
/// that comes from a newer schema is moved aside instead of being loaded
/// as garbage. At most `quarantineLimit` quarantined files are kept.
public actor RecommendationPersistenceSystem {
    /// A decode hook for files written by a newer schema. Returning nil
    /// (the default) quarantines the file instead of loading it.
    public typealias MigrationHandler = @Sendable (_ fromVersion: Int, _ data: Data) -> Data?

    private let storage: any RecommendationStorageLocation
    private let logger: any RecommendationLogger
    private let migration: MigrationHandler?
    /// Number of quarantined files kept per scope.
    private let quarantineLimit = 3
    /// The last snapshot this actor read or wrote. Saves build on it so a
    /// racing profile flush and model save cannot lose each other's data.
    private var latest: RecommendationLearningSnapshot?
    private var activeScope: String?

    public init(
        storage: any RecommendationStorageLocation,
        logger: any RecommendationLogger = NoRecommendationLogger(),
        migration: MigrationHandler? = nil
    ) {
        self.storage = storage
        self.logger = logger
        self.migration = migration
    }

    /// The root holding every scope's data.
    private var profilesRoot: URL {
        storage.persistentRoot
            .appendingPathComponent("RecommendationKit", isDirectory: true)
            .appendingPathComponent("profiles", isDirectory: true)
    }

    /// The legacy, scope-less directory. Read for migration only.
    private var legacyRoot: URL {
        storage.persistentRoot.appendingPathComponent("RecommendationKit", isDirectory: true)
    }

    private func directory(for scope: String?) -> URL {
        guard let scope else { return profilesRoot }
        return profilesRoot.appendingPathComponent(
            IndividualPersonalizationSystem.sanitize(scope), isDirectory: true
        )
    }

    /// The file for the currently selected scope, or the profiles root
    /// when no scope was selected (callers that still support the legacy
    /// single-profile layout).
    public var fileURL: URL { fileURL(for: activeScope) }

    public func fileURL(for scope: String?) -> URL {
        directory(for: scope).appendingPathComponent("learning.json")
    }

    /// Selects the scope every unscoped call reads and writes. The next
    /// `load()` re-reads that scope's file, so switching scopes never
    /// keeps the previous scope's state live.
    public func selectScope(_ scope: String) {
        activeScope = scope
        latest = nil
    }

    public func load() -> RecommendationLearningSnapshot? { load(scope: activeScope) }

    /// Loads one scope's snapshot. A snapshot that belongs to another
    /// scope, that fails its checksum, that is unreadable, or that comes
    /// from a newer schema is quarantined and reported as missing.
    public func load(scope: String?) -> RecommendationLearningSnapshot? {
        let url = fileURL(for: scope)
        var migratedLegacy = false
        if !FileManager.default.fileExists(atPath: url.path), migrateLegacySnapshot(into: scope) {
            migratedLegacy = true
        }
        guard let snapshot = decodeSnapshot(at: url, expectedScope: scope) else {
            if migratedLegacy { latest = nil }
            return nil
        }
        latest = snapshot
        return snapshot
    }

    @discardableResult
    public func save(
        profile: UserMusicProfile,
        models: [PersonalizationModel],
        safeUserScope: String,
        feedback: RecommendationFeedbackSystem.State? = nil,
        events: [ListeningEvent]? = nil
    ) -> Bool {
        activeScope = safeUserScope
        let snapshot = RecommendationLearningSnapshot(
            safeUserScope: safeUserScope,
            profile: profile,
            models: models,
            feedback: feedback ?? latest?.feedback,
            recentEvents: events ?? latest?.recentEvents
        )
        latest = snapshot
        return write(snapshot, for: safeUserScope)
    }

    /// Saves trained models without a cached profile snapshot. When no
    /// file exists yet (the normal first run), a fresh snapshot is
    /// written instead of silently dropping the models.
    @discardableResult
    public func save(
        models: [PersonalizationModel],
        safeUserScope: String? = nil,
        feedback: RecommendationFeedbackSystem.State? = nil
    ) -> Bool {
        let scope = safeUserScope ?? activeScope
        let base = latest ?? load(scope: scope)
        if base == nil {
            logger.log("persistence", "no snapshot file; writing a fresh one for the trained models")
        }
        let resolvedScope = safeUserScope ?? base?.safeUserScope ?? scope ?? "default"
        let snapshot = RecommendationLearningSnapshot(
            safeUserScope: resolvedScope,
            profile: base?.profile ?? UserMusicProfile(),
            models: models,
            feedback: feedback ?? base?.feedback,
            recentEvents: base?.recentEvents
        )
        latest = snapshot
        return write(snapshot, for: resolvedScope)
    }

    /// Validates and installs an externally supplied snapshot (the import
    /// counterpart of `export()`). The data must decode to a snapshot
    /// whose scope matches, otherwise it is rejected.
    @discardableResult
    public func restore(_ data: Data, scope: String? = nil) -> Bool {
        let decoder = JSONDecoder()
        guard let snapshot = try? decoder.decode(RecommendationLearningSnapshot.self, from: data) else {
            logger.log("persistence", "import rejected: unreadable snapshot")
            return false
        }
        if let scope, IndividualPersonalizationSystem.sanitize(snapshot.safeUserScope)
            != IndividualPersonalizationSystem.sanitize(scope) {
            logger.log("persistence", "import rejected: snapshot belongs to another scope")
            return false
        }
        guard snapshot.schemaVersion <= RecommendationLearningSnapshot.currentSchemaVersion else {
            logger.log("persistence", "import rejected: snapshot from a newer schema")
            return false
        }
        var installed = snapshot
        if let expected = snapshot.checksum,
           Self.checksum(for: snapshot) != expected {
            logger.log("persistence", "import rejected: checksum mismatch")
            return false
        }
        installed.savedAt = Date()
        latest = installed
        return write(installed, for: snapshot.safeUserScope)
    }

    /// Removes every scope's data and the legacy file.
    public func deleteAll() {
        try? FileManager.default.removeItem(at: profilesRoot)
        try? FileManager.default.removeItem(at: legacyRoot.appendingPathComponent("learning.json"))
        latest = nil
    }

    /// Removes one scope's data only.
    public func deleteScope(_ scope: String) {
        try? FileManager.default.removeItem(at: directory(for: scope))
        if IndividualPersonalizationSystem.sanitize(activeScope ?? "") ==
            IndividualPersonalizationSystem.sanitize(scope) {
            latest = nil
        }
    }

    public func export() -> Data? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return data
    }

    // MARK: - Reading

    private func decodeSnapshot(
        at url: URL,
        expectedScope: String?
    ) -> RecommendationLearningSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url) else {
            logger.log("persistence", "snapshot unreadable; keeping it aside")
            quarantine(url)
            return nil
        }
        guard var snapshot = try? JSONDecoder().decode(RecommendationLearningSnapshot.self, from: data) else {
            logger.log("persistence", "unreadable snapshot moved aside")
            quarantine(url)
            return nil
        }
        if snapshot.schemaVersion > RecommendationLearningSnapshot.currentSchemaVersion {
            if let migrated = migration?(snapshot.schemaVersion, data),
               let decoded = try? JSONDecoder().decode(RecommendationLearningSnapshot.self, from: migrated),
               decoded.schemaVersion <= RecommendationLearningSnapshot.currentSchemaVersion {
                snapshot = decoded
                logger.log("persistence", "snapshot migrated from schema \(decoded.schemaVersion)")
            } else {
                logger.log("persistence", "snapshot from a newer schema; keeping it aside")
                quarantine(url)
                return nil
            }
        }
        if let expectedScope,
           IndividualPersonalizationSystem.sanitize(snapshot.safeUserScope)
            != IndividualPersonalizationSystem.sanitize(expectedScope) {
            logger.log("persistence", "snapshot belongs to another scope; ignored")
            return nil
        }
        if snapshot.schemaVersion >= 2 {
            guard let expected = snapshot.checksum,
                  Self.checksum(for: snapshot) == expected else {
                logger.log("persistence", "snapshot checksum mismatch; keeping it aside")
                quarantine(url)
                return nil
            }
        } else {
            logger.log("persistence", "schema-v1 snapshot accepted without a checksum")
        }
        return snapshot
    }

    private func migrateLegacySnapshot(into scope: String?) -> Bool {
        let legacyURL = legacyRoot.appendingPathComponent("learning.json")
        guard FileManager.default.fileExists(atPath: legacyURL.path) else { return false }
        guard let snapshot = decodeSnapshot(at: legacyURL, expectedScope: nil) else { return false }
        if let scope,
           IndividualPersonalizationSystem.sanitize(snapshot.safeUserScope)
            != IndividualPersonalizationSystem.sanitize(scope) {
            logger.log("persistence", "legacy snapshot belongs to another scope; not migrated")
            return false
        }
        let migrated = write(snapshot, for: snapshot.safeUserScope)
        if migrated {
            try? FileManager.default.removeItem(at: legacyURL)
            logger.log("persistence", "legacy scope-less snapshot migrated")
        }
        return migrated
    }

    // MARK: - Writing

    private func write(
        _ snapshot: RecommendationLearningSnapshot,
        for scope: String
    ) -> Bool {
        var sealed = snapshot
        sealed.schemaVersion = max(
            sealed.schemaVersion, RecommendationLearningSnapshot.currentSchemaVersion
        )
        sealed.savedAt = Date()
        sealed.checksum = Self.checksum(for: sealed)
        guard let data = try? JSONEncoder().encode(sealed) else {
            logger.log("persistence", "encode failed")
            return false
        }
        let url = fileURL(for: scope)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            logger.log("persistence", "write failed")
            return false
        }
    }

    // MARK: - Integrity

    private struct ChecksumPayload: Encodable {
        var schemaVersion: Int
        var safeUserScope: String
        var profile: UserMusicProfile
        var models: [PersonalizationModel]
        var recentEvents: [ListeningEvent]?
    }

    static func checksum(for snapshot: RecommendationLearningSnapshot) -> UInt64? {
        let payload = ChecksumPayload(
            schemaVersion: snapshot.schemaVersion,
            safeUserScope: snapshot.safeUserScope,
            profile: snapshot.profile,
            models: snapshot.models,
            recentEvents: snapshot.recentEvents
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload) else { return nil }
        return fnv1a(data)
    }

    private static func fnv1a(_ data: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    // MARK: - Quarantine

    /// Moves an unusable file aside and prunes older quarantined files so
    /// the directory cannot grow without bound.
    private func quarantine(_ url: URL) {
        let directory = url.deletingLastPathComponent()
        let aside = directory.appendingPathComponent("learning.unreadable.json")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        pruneQuarantine(in: directory)
    }

    private func pruneQuarantine(in directory: URL) {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let quarantined = contents
            .filter { $0.lastPathComponent.hasPrefix("learning.unreadable") }
            .sorted { lhs, rhs in
                let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return left > right
            }
        for stale in quarantined.dropFirst(quarantineLimit) {
            try? FileManager.default.removeItem(at: stale)
        }
    }
}
