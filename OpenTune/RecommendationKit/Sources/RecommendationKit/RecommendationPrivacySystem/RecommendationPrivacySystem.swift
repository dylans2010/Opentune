import Foundation

public struct RecommendationPrivacySystem: Sendable {
    private let persistence: RecommendationPersistenceSystem
    private let scope: IndividualPersonalizationSystem
    private let logger: any RecommendationLogger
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

    @discardableResult
    public func deleteLearning(for scope: IndividualPersonalizationSystem.Scope) async -> Bool {
        await persistence.deleteScope(scope.identifier)
        let fileURL = await persistence.fileURL(for: scope.identifier)
        let stillExists = FileManager.default.fileExists(atPath: fileURL.path)
        logger.log("privacy", "scope learning state deleted: \(!stillExists)")
        return !stillExists
    }

    public func exportLearningState() async -> Data? {
        await persistence.export()
    }

    @discardableResult
    public func importLearningState(_ data: Data) async -> Bool {
        let scopeIdentifier = await scope.activeScope.identifier
        return await persistence.restore(data, scope: scopeIdentifier)
    }

    public func verifyIsolation() async -> [String] {
        await scope.isolationIssues()
    }

    public var storedDataDescription: [String] {
        [
            "Learning profile (affinities, play/skip counts, recent ids), plain JSON",
            "Personalization model weights per recommendation objective, plain JSON",
            "Recommendation feedback outcomes held in memory for this launch",
            "Analysis feature caches (disposable, in memory)",
        ]
    }

    public func storageLocationDescription() async -> String {
        await persistence.fileURL.path
    }
}
