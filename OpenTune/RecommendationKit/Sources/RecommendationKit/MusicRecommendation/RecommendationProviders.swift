import Foundation

public protocol RecommendationCatalog: Sendable {
    func item(id: String) async -> MusicItem?
    func libraryItems(limit: Int) async -> [MusicItem]
    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem]
    func searchItems(matching query: String, limit: Int) async -> [MusicItem]
    func popularItems(limit: Int) async -> [MusicItem]
    func audioSamples(for id: String) async -> RecommendationAudioSamples?
}

public struct RecommendationAudioSamples: Sendable, Hashable {
    public var samples: [Float]
    public var sampleRate: Double
    public var version: String

    public init(samples: [Float], sampleRate: Double, version: String) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.version = version
    }
}

public extension RecommendationCatalog {
    func libraryItems(limit: Int) async -> [MusicItem] { [] }
    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem] { [] }
    func searchItems(matching query: String, limit: Int) async -> [MusicItem] { [] }
    func popularItems(limit: Int) async -> [MusicItem] { [] }
    func audioSamples(for id: String) async -> RecommendationAudioSamples? { nil }
}

public protocol RecommendationStorageLocation: Sendable {
    var persistentRoot: URL { get }
    var cacheRoot: URL { get }
}

public struct RecommendationInstruction: Hashable, Sendable {
    public var objective: RecommendationObjective?
    public var artistNames: [String]
    public var genreNames: [String]
    public var keywords: [String]
    public var explorationRate: Double?

    public init(
        objective: RecommendationObjective? = nil,
        artistNames: [String] = [],
        genreNames: [String] = [],
        keywords: [String] = [],
        explorationRate: Double? = nil
    ) {
        self.objective = objective
        self.artistNames = artistNames
        self.genreNames = genreNames
        self.keywords = keywords
        self.explorationRate = explorationRate
    }

    public static let empty = RecommendationInstruction()
}

public protocol RecommendationQueryInterpreter: Sendable {
    func interpret(_ instruction: String) async -> RecommendationInstruction?
}

public struct NoRecommendationQueryInterpreter: RecommendationQueryInterpreter {
    public init() {}
    public func interpret(_ instruction: String) async -> RecommendationInstruction? { nil }
}

public protocol RecommendationWorkScheduler: Sendable {
    func schedule(_ work: @escaping @Sendable () async -> Void)
}

public struct InlineRecommendationWorkScheduler: RecommendationWorkScheduler {
    public init() {}
    public func schedule(_ work: @escaping @Sendable () async -> Void) {
        Task(priority: .utility) { await work() }
    }
}

public protocol RecommendationLogger: Sendable {
    func log(_ category: String, _ message: String)
}

public struct NoRecommendationLogger: RecommendationLogger {
    public init() {}
    public func log(_ category: String, _ message: String) {}
}
