import Foundation

/// Enforces the privacy contract: everything is local, one user's data
/// never personalizes another, and deletion really removes the learned
/// state. It performs no network calls and holds no analytics.
///
/// The persisted state is **plain JSON, not encrypted**, and it is written
/// under the application's persistent root, so the operating system
/// includes it in normal device and iCloud backups unless the host excludes
/// that directory. It is one file per personalization scope.
public struct RecommendationPrivacySystem: Sendable {
    private let persistence: RecommendationPersistenceSystem
    private let scope: IndividualPersonalizationSystem
    private let logger: any RecommendationLogger
    /// A hook the host installs so deleting learning also purges the
    /// trained models kept outside the persisted snapshot.
    private let purgeModels: (@Sendable () async -> Void)?

    public init(
        persistence: RecommendationPersistenceSystem,
        scope: IndividualPersonalizationSystem,
        logger: any RecommendationLogger = NoRecommendationLogger(),
        purgeModels: (@Sendable () async -> Void)? = nil
    ) {
        self.persistence = persistence
        self.scope = scope
        self.logger = logger
        self.purgeModels = purgeModels
    }

    /// Removes the persisted learning state, purges the trained models
    /// held in memory, and resets the active scope. Returns false if the
    /// file could not be removed.
    @discardableResult
    public func deleteAllLearning() async -> Bool {
        await persistence.deleteAll()
        await purgeModels?()
        await scope.resetActiveScope()
        let fileURL = await persistence.fileURL
        let stillExists = FileManager.default.fileExists(atPath: fileURL.path)
        logger.log("privacy", "learning state deleted: \(!stillExists)")
        return !stillExists
    }

    /// Removes one scope's persisted learning state only.
    @discardableResult
    public func deleteLearning(for scope: IndividualPersonalizationSystem.Scope) async -> Bool {
        await persistence.deleteScope(scope.identifier)
        let fileURL = await persistence.fileURL(for: scope.identifier)
        let stillExists = FileManager.default.fileExists(atPath: fileURL.path)
        logger.log("privacy", "scope learning state deleted: \(!stillExists)")
        return !stillExists
    }

    /// Exports the user's own state as JSON for an explicit backup. The
    /// file is plain text; it is not encrypted.
    public func exportLearningState() async -> Data? {
        await persistence.export()
    }

    /// Restores a previously exported state. The snapshot is validated
    /// (schema, scope and checksum) before it is installed.
    @discardableResult
    public func importLearningState(_ data: Data) async -> Bool {
        let scopeIdentifier = await scope.activeScope.identifier
        return await persistence.restore(data, scope: scopeIdentifier)
    }

    public func verifyIsolation() async -> [String] {
        await scope.isolationIssues()
    }

    /// The list of data the package keeps, for a transparent privacy
    /// description. No item is transmitted anywhere.
    public var storedDataDescription: [String] {
        [
            "Learning profile (affinities, play/skip counts, recent ids), plain JSON",
            "Personalization model weights per recommendation objective, plain JSON",
            "Recommendation feedback outcomes held in memory for this launch",
            "Analysis feature caches (disposable, in memory)",
        ]
    }

    /// Where the data lives, so the settings screen can name it.
    public func storageLocationDescription() async -> String {
        await persistence.fileURL.path
    }
}
