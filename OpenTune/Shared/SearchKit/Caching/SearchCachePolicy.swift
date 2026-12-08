import Foundation

struct SearchCachedResults: Codable, Sendable {
    var candidates: [SearchCandidate]
    var continuations: [String: String]
    var storedAt: Date
    var isNegative: Bool
}

struct SearchCacheEnvelope<Value: Codable & Sendable>: Codable, Sendable {
    var version: Int
    var key: String
    var storedAt: Date
    var isComplete: Bool
    var value: Value
}

struct SearchCachedSuggestions: Codable, Sendable {
    var suggestions: [String]
}

struct SearchCachedEntity: Codable, Sendable {
    var entity: SearchEntity
    var storedAt: Date
}

enum SearchCacheFreshness: Sendable {
    case fresh
    case stale
    case expired
}

struct SearchCachePolicy: Sendable {
    static let shortQueryLength = 3
    static let shortenedLifetimeDivisor: Double = 3
    static let entityMemoryEntries = 600
    static let entityShardCount = 16
    static let entityShardCapacity = 300
    static let suggestionMemoryFactor = 2
    static let flushDelay = Duration.milliseconds(400)
    static let minimumMemoryEntries = 4

    var configuration: SearchConfiguration
    var scale: Double = 1

    private var clampedScale: Double { min(max(scale, 0.1), 1) }

    var resultMemoryCapacity: Int {
        max(Self.minimumMemoryEntries, Int(Double(configuration.memoryCacheEntries) * clampedScale))
    }

    var suggestionMemoryCapacity: Int {
        resultMemoryCapacity * Self.suggestionMemoryFactor
    }

    var entityMemoryCapacity: Int {
        max(Self.minimumMemoryEntries * 8, Int(Double(Self.entityMemoryEntries) * clampedScale))
    }

    var diskByteLimit: Int64 {
        Int64(Double(configuration.diskCacheBytes) * clampedScale)
    }

    var maximumDiskAge: TimeInterval {
        max(configuration.resultStaleTTL, configuration.suggestionTTL)
    }

    func freshLifetime(queryLength: Int, isComplete: Bool) -> TimeInterval {
        let shortened = queryLength < Self.shortQueryLength || !isComplete
        return shortened ? configuration.resultFreshTTL / Self.shortenedLifetimeDivisor : configuration.resultFreshTTL
    }

    func freshness(storedAt: Date, queryLength: Int, isComplete: Bool, isNegative: Bool, now: Date) -> SearchCacheFreshness {
        let age = now.timeIntervalSince(storedAt)
        guard age >= -60 else { return .expired }
        if isNegative { return age <= configuration.negativeResultTTL ? .fresh : .expired }
        if age <= freshLifetime(queryLength: queryLength, isComplete: isComplete) { return .fresh }
        return age <= configuration.resultStaleTTL ? .stale : .expired
    }

    func isSuggestionValid(storedAt: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(storedAt)
        return age >= -60 && age <= configuration.suggestionTTL
    }
}
