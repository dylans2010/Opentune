import Foundation

public actor IndividualPersonalizationSystem {
    public struct Scope: Hashable, Codable, Sendable {
        public var identifier: String

        public init(identifier: String) {
            self.identifier = IndividualPersonalizationSystem.sanitize(identifier)
        }
    }

    public private(set) var activeScope: Scope
    private let storage: any RecommendationStorageLocation
    private let logger: any RecommendationLogger
    private let persistence: RecommendationPersistenceSystem?

    public init(
        scopeIdentifier: String = "default",
        storage: any RecommendationStorageLocation,
        logger: any RecommendationLogger = NoRecommendationLogger(),
        persistence: RecommendationPersistenceSystem? = nil
    ) {
        activeScope = Scope(identifier: scopeIdentifier)
        self.storage = storage
        self.logger = logger
        self.persistence = persistence
    }

    public static func sanitize(_ identifier: String) -> String {
        var result = ""
        var lastWasDash = false
        for character in identifier.lowercased() {
            if character.isLetter || character.isNumber {
                result.append(character)
                lastWasDash = false
            } else if !lastWasDash, !result.isEmpty {
                result.append("-")
                lastWasDash = true
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        return result.isEmpty ? "default" : String(result.prefix(64))
    }

    public func activate(_ scope: Scope) async {
        guard scope != activeScope else {
            await persistence?.selectScope(scope.identifier)
            return
        }
        activeScope = scope
        await persistence?.selectScope(scope.identifier)
        logger.log("isolation", "activated a personalization scope; its state is reloaded")
    }

    public func currentScopeIdentifier() -> String { activeScope.identifier }

    public func persistentRoot(for scope: Scope) -> URL {
        storage.persistentRoot
            .appendingPathComponent("RecommendationKit", isDirectory: true)
            .appendingPathComponent("profiles", isDirectory: true)
            .appendingPathComponent(scope.identifier, isDirectory: true)
    }

    public var activePersistentRoot: URL { persistentRoot(for: activeScope) }

    public func resetActiveScope() {
        try? FileManager.default.removeItem(at: activePersistentRoot)
        logger.log("isolation", "reset the active personalization scope")
    }

    public func scopesWithData() -> [String] {
        let root = storage.persistentRoot
            .appendingPathComponent("RecommendationKit", isDirectory: true)
            .appendingPathComponent("profiles", isDirectory: true)
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return contents.sorted()
    }

    public func isolationIssues() -> [String] {
        var issues: [String] = []
        let root = storage.persistentRoot
            .appendingPathComponent("RecommendationKit", isDirectory: true)
            .appendingPathComponent("profiles", isDirectory: true)
        if activeScope.identifier == ".." || activeScope.identifier.isEmpty {
            issues.append("invalid active scope identifier")
        }
        let activeRoot = activePersistentRoot.standardizedFileURL
        let profilesRoot = root.standardizedFileURL
        guard activeRoot.path.hasPrefix(profilesRoot.path + "/") else {
            issues.append("active scope escapes the profiles root")
            return issues
        }
        for scope in scopesWithData() {
            let path = root.appendingPathComponent(scope, isDirectory: true).standardizedFileURL
            if scope == ".." || scope.isEmpty {
                issues.append("invalid scope directory \(scope)")
            }
            guard path.path.hasPrefix(profilesRoot.path + "/") else {
                issues.append("scope \(scope) escapes the profiles root")
                continue
            }
        }
        return issues
    }
}
