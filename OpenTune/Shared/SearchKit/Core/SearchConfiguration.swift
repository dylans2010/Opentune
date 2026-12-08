import Foundation

struct SearchWorkloadPolicy: Hashable, Sendable {
    var maxRemoteConcurrency: Int
    var allowsSemanticAnalysis: Bool
    var allowsIndexMaintenance: Bool
    var allowsArtworkPrefetch: Bool
    var allowsRemoteAutocomplete: Bool
    var debounceMultiplier: Double
    var retainedResultLimit: Int
    var cacheScale: Double

    static let standard = SearchWorkloadPolicy(
        maxRemoteConcurrency: 3, allowsSemanticAnalysis: true, allowsIndexMaintenance: true,
        allowsArtworkPrefetch: true, allowsRemoteAutocomplete: true, debounceMultiplier: 1,
        retainedResultLimit: 200, cacheScale: 1
    )

    static let constrained = SearchWorkloadPolicy(
        maxRemoteConcurrency: 1, allowsSemanticAnalysis: false, allowsIndexMaintenance: false,
        allowsArtworkPrefetch: false, allowsRemoteAutocomplete: false, debounceMultiplier: 1.6,
        retainedResultLimit: 80, cacheScale: 0.5
    )
}

struct SearchConfiguration: Sendable {
    var enabledCategories: [SearchCategory]
    var baseDebounce: Duration
    var minimumDebounce: Duration
    var remoteTimeout: Duration
    var radioTimeout: Duration
    var suggestionTimeout: Duration
    var maxSuggestions: Int
    var sectionPreviewLimit: Int
    var localResultLimit: Int
    var fuzzyCandidateLimit: Int
    var historyQueryLimit: Int
    var historyResultLimit: Int
    var historyRetention: TimeInterval
    var memoryCacheEntries: Int
    var diskCacheBytes: Int64
    var resultFreshTTL: TimeInterval
    var resultStaleTTL: TimeInterval
    var negativeResultTTL: TimeInterval
    var suggestionTTL: TimeInterval
    var maxIndexedCatalogEntities: Int
    var maxIndexedLyrics: Int
    var topResultMinimumTier: SearchRelevanceTier

    static let standard = SearchConfiguration(
        enabledCategories: SearchCategory.allCases,
        baseDebounce: .milliseconds(220),
        minimumDebounce: .milliseconds(90),
        remoteTimeout: .seconds(8),
        radioTimeout: .seconds(6),
        suggestionTimeout: .seconds(3),
        maxSuggestions: 6,
        sectionPreviewLimit: 4,
        localResultLimit: 60,
        fuzzyCandidateLimit: 120,
        historyQueryLimit: 30,
        historyResultLimit: 30,
        historyRetention: 90 * 24 * 3600,
        memoryCacheEntries: 48,
        diskCacheBytes: 12 * 1024 * 1024,
        resultFreshTTL: 15 * 60,
        resultStaleTTL: 7 * 24 * 3600,
        negativeResultTTL: 5 * 60,
        suggestionTTL: 24 * 3600,
        maxIndexedCatalogEntities: 20_000,
        maxIndexedLyrics: 2_000,
        topResultMinimumTier: .strongMetadata
    )
}
