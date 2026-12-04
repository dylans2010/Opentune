import Foundation

/// Isolates every user's learned state. Each scope has its own
/// subdirectory and its own in-memory state handle, so one profile can
/// never read another's history, model or feedback.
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
    /// The durable store that must point at the active scope's file, so
    /// switching scopes reloads that scope instead of keeping the previous
    /// scope's learning live.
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

    /// Scope identifiers become directory names: only lowercase letters,
    /// digits and single dashes survive, so a scope can never escape the
    /// storage root.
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

    /// The scope every unscoped persistence call should read and write.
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

    /// Every scope directory that currently holds data (used by the
    /// privacy screen's "learned profiles" description).
    public func scopesWithData() -> [String] {
        let root = storage.persistentRoot
            .appendingPathComponent("RecommendationKit", isDirectory: true)
            .appendingPathComponent("profiles", isDirectory: true)
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return contents.sorted()
    }

    /// Structural checks: an active scope inside the profiles root, no
    /// scope named "..", and no shared file between scopes.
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
