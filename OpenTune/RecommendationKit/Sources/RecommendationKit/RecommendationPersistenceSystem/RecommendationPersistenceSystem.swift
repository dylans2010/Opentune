import Foundation

/// Everything the package persists for one user. Decoding is additive:
/// a missing field keeps its default and a migrated snapshot still
/// loads. The encoded schema version gates future migrations.
public struct RecommendationLearningSnapshot: Codable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var safeUserScope: String
    public var profile: UserMusicProfile
    public var models: [PersonalizationModel]
    public var savedAt: Date

    public init(
        schemaVersion: Int = RecommendationLearningSnapshot.currentSchemaVersion,
        safeUserScope: String,
        profile: UserMusicProfile,
        models: [PersonalizationModel],
        savedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.safeUserScope = safeUserScope
        self.profile = profile
        self.models = models
        self.savedAt = savedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        safeUserScope = try container.decodeIfPresent(String.self, forKey: .safeUserScope) ?? "default"
        profile = try container.decodeIfPresent(UserMusicProfile.self, forKey: .profile) ?? UserMusicProfile()
        models = try container.decodeIfPresent([PersonalizationModel].self, forKey: .models) ?? []
        savedAt = try container.decodeIfPresent(Date.self, forKey: .savedAt) ?? .distantPast
    }
}

/// Persists the learned profile and models atomically under the
/// application's persistent storage root. A corrupt file is moved aside
/// and reported as missing rather than crashing or silently loading
/// garbage.
public actor RecommendationPersistenceSystem {
    private let storage: any RecommendationStorageLocation
    private let logger: any RecommendationLogger
    private var saveInFlight = false

    public init(
        storage: any RecommendationStorageLocation,
        logger: any RecommendationLogger = NoRecommendationLogger()
    ) {
        self.storage = storage
        self.logger = logger
    }

    private var directory: URL {
        storage.persistentRoot.appendingPathComponent("RecommendationKit", isDirectory: true)
    }

    public var fileURL: URL { directory.appendingPathComponent("learning.json") }

    public func load() -> RecommendationLearningSnapshot? {
        let url = fileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            let snapshot = try JSONDecoder().decode(RecommendationLearningSnapshot.self, from: data)
            guard snapshot.schemaVersion <= RecommendationLearningSnapshot.currentSchemaVersion else {
                logger.log("persistence", "snapshot from a newer schema; keeping it aside")
                moveAside(url)
                return nil
            }
            return snapshot
        } catch {
            logger.log("persistence", "unreadable snapshot moved aside")
            moveAside(url)
            return nil
        }
    }

    @discardableResult
    public func save(profile: UserMusicProfile, models: [PersonalizationModel], safeUserScope: String) -> Bool {
        let snapshot = RecommendationLearningSnapshot(
            safeUserScope: safeUserScope,
            profile: profile,
            models: models
        )
        return write(snapshot)
    }

    @discardableResult
    public func save(models: [PersonalizationModel]) -> Bool {
        guard let existing = load() else { return false }
        let snapshot = RecommendationLearningSnapshot(
            safeUserScope: existing.safeUserScope,
            profile: existing.profile,
            models: models
        )
        return write(snapshot)
    }

    private func write(_ snapshot: RecommendationLearningSnapshot) -> Bool {
        guard let data = try? JSONEncoder().encode(snapshot) else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            logger.log("persistence", "write failed")
            return false
        }
    }

    public func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    public func export() -> Data? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return data
    }

    private func moveAside(_ url: URL) {
        let aside = directory.appendingPathComponent("learning.unreadable.json")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
    }
}
