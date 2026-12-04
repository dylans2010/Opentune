import Foundation

// The package-owned protocols through which the application supplies
// everything RecommendationKit needs. The concrete implementations live in
// the app (or in tests); the package never imports OpenTuneCore and never
// creates its own network or catalog client.

/// Read-only access to the music catalog and local library. Every item
/// returned here must be a real catalog entity; the package resolves
/// recommendations exclusively through these methods.
public protocol RecommendationCatalog: Sendable {
    func item(id: String) async -> MusicItem?
    func libraryItems(limit: Int) async -> [MusicItem]
    /// Related entities of the same kind, e.g. radio/similar tracks,
    /// related artists or albums. May return `[]`.
    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem]
    func searchItems(matching query: String, limit: Int) async -> [MusicItem]
    /// Non-personalized popular items, used only as a cold-start /
    /// evaluation baseline. May return `[]`.
    func popularItems(limit: Int) async -> [MusicItem]
    /// Authorized, already-local PCM for one track (never downloaded per
    /// request). `nil` when the catalog holds no decodable local audio,
    /// which is the normal case and keeps acoustic features explicitly
    /// unavailable rather than guessed.
    func audioSamples(for id: String) async -> RecommendationAudioSamples?
}

/// Mono PCM the catalog may legally expose for on-device acoustic
/// analysis, plus the audio identity it was decoded from.
public struct RecommendationAudioSamples: Sendable, Hashable {
    public var samples: [Float]
    public var sampleRate: Double
    /// A stable identity for these exact samples (file revision). A new
    /// version forces re-analysis instead of reusing stale data.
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

/// Storage locations injected by the application. Persistent learning
/// state belongs under `persistentRoot` (Application Support); disposable
/// caches belong under `cacheRoot` (Caches).
public protocol RecommendationStorageLocation: Sendable {
    var persistentRoot: URL { get }
    var cacheRoot: URL { get }
}

/// Optional natural-language interpretation of a musical instruction
/// (for example an Apple Foundation Models integration). The package never
/// invents a track from it: an interpreted instruction only shapes
/// queries and filters applied to the real catalog.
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

/// Heavy work (training, analysis) is deferred through this scheduler so
/// the package respects playback, Low Power Mode and thermal pressure.
/// The app implements it with its `BackgroundWorkCoordinator`.
public protocol RecommendationWorkScheduler: Sendable {
    func schedule(_ work: @escaping @Sendable () async -> Void)
}

public struct InlineRecommendationWorkScheduler: RecommendationWorkScheduler {
    public init() {}
    public func schedule(_ work: @escaping @Sendable () async -> Void) {
        Task(priority: .utility) { await work() }
    }
}

/// Diagnostic logging. Defaults to a no-op so the package never prints
/// user data unless the app opts in.
public protocol RecommendationLogger: Sendable {
    func log(_ category: String, _ message: String)
}

public struct NoRecommendationLogger: RecommendationLogger {
    public init() {}
    public func log(_ category: String, _ message: String) {}
}
