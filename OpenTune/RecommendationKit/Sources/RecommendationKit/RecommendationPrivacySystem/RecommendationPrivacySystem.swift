import Foundation

/// Enforces the privacy contract: everything is local, one user's data
/// never personalizes another, and deletion really removes the learned
/// state. It performs no network calls and holds no analytics.
public struct RecommendationPrivacySystem: Sendable {
    private let persistence: RecommendationPersistenceSystem
    private let scope: IndividualPersonalizationSystem
    private let logger: any RecommendationLogger

    public init(
        persistence: RecommendationPersistenceSystem,
        scope: IndividualPersonalizationSystem,
        logger: any RecommendationLogger = NoRecommendationLogger()
    ) {
        self.persistence = persistence
        self.scope = scope
        self.logger = logger
    }

    /// Removes the persisted learning state and the active scope's
    /// in-memory state. Returns false if the file could not be removed.
    @discardableResult
    public func deleteAllLearning() async -> Bool {
        await persistence.deleteAll()
        await scope.resetActiveScope()
        let fileURL = await persistence.fileURL
        let stillExists = FileManager.default.fileExists(atPath: fileURL.path)
        logger.log("privacy", "learning state deleted: \(!stillExists)")
        return !stillExists
    }

    /// Exports the user's own state as JSON for an explicit backup.
    public func exportLearningState() async -> Data? {
        await persistence.export()
    }

    public func verifyIsolation() async -> [String] {
        await scope.isolationIssues()
    }

    /// The list of data the package keeps, for a transparent privacy
    /// description. No item is transmitted anywhere.
    public var storedDataDescription: [String] {
        [
            "Learning profile (affinities, play/skip counts, recent ids)",
            "Personalization model weights per recommendation objective",
            "Recommendation feedback outcomes",
            "Analysis feature caches (disposable)",
        ]
    }
}
