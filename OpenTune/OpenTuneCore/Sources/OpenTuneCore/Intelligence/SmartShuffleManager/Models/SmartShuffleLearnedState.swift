import Foundation

/// Portable, account-level Smart Shuffle state. It contains only learned
/// preferences and short lists of avoid rules/exposures, never raw audio or a
/// listening log, so it can be restored on a second device.
public struct SmartShuffleLearnedState: Codable, Equatable, Sendable {
    public var avoidedSongIds: Set<String>
    public var avoidedArtistKeys: Set<String>
    public var rejectedSongIds: Set<String>
    /// Recently recommended external songs, with when they were offered. Used
    /// to avoid re-serving the same suggestion every queue build.
    public var exposedRecommendationIds: [String: Date]
    public var skipCounts: [String: Int]
    public var completionCounts: [String: Int]
    public var updatedAt: Date
    public var revision: Int

    public static let empty = SmartShuffleLearnedState()

    public init(
        avoidedSongIds: Set<String> = [],
        avoidedArtistKeys: Set<String> = [],
        rejectedSongIds: Set<String> = [],
        exposedRecommendationIds: [String: Date] = [:],
        skipCounts: [String: Int] = [:],
        completionCounts: [String: Int] = [:],
        updatedAt: Date = .distantPast,
        revision: Int = 0
    ) {
        self.avoidedSongIds = avoidedSongIds
        self.avoidedArtistKeys = avoidedArtistKeys
        self.rejectedSongIds = rejectedSongIds
        self.exposedRecommendationIds = exposedRecommendationIds
        self.skipCounts = skipCounts
        self.completionCounts = completionCounts
        self.updatedAt = updatedAt
        self.revision = revision
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            avoidedSongIds: try c.decodeIfPresent(Set<String>.self, forKey: .avoidedSongIds) ?? [],
            avoidedArtistKeys: try c.decodeIfPresent(Set<String>.self, forKey: .avoidedArtistKeys) ?? [],
            rejectedSongIds: try c.decodeIfPresent(Set<String>.self, forKey: .rejectedSongIds) ?? [],
            exposedRecommendationIds: try c.decodeIfPresent([String: Date].self, forKey: .exposedRecommendationIds) ?? [:],
            skipCounts: try c.decodeIfPresent([String: Int].self, forKey: .skipCounts) ?? [:],
            completionCounts: try c.decodeIfPresent([String: Int].self, forKey: .completionCounts) ?? [:],
            updatedAt: try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast,
            revision: try c.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        )
    }

    /// Bounds every set so the synced document stays small on a device that has
    /// been shuffling for years.
    public mutating func trim(now: Date = Date()) {
        if avoidedSongIds.count > 500 { avoidedSongIds = Set(avoidedSongIds.suffix(500)) }
        if avoidedArtistKeys.count > 200 { avoidedArtistKeys = Set(avoidedArtistKeys.suffix(200)) }
        if rejectedSongIds.count > 500 { rejectedSongIds = Set(rejectedSongIds.suffix(500)) }
        if skipCounts.count > 800 {
            let keep = Set(skipCounts.sorted { $0.value > $1.value }.prefix(800).map(\.key))
            skipCounts = skipCounts.filter { keep.contains($0.key) }
        }
        if completionCounts.count > 800 {
            let keep = Set(completionCounts.sorted { $0.value > $1.value }.prefix(800).map(\.key))
            completionCounts = completionCounts.filter { keep.contains($0.key) }
        }
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        exposedRecommendationIds = exposedRecommendationIds.filter { $0.value >= cutoff }
        if exposedRecommendationIds.count > 400 {
            let keep = Set(exposedRecommendationIds.sorted { $0.value > $1.value }.prefix(400).map(\.key))
            exposedRecommendationIds = exposedRecommendationIds.filter { keep.contains($0.key) }
        }
    }

    public func wasExposed(_ videoId: String, within interval: TimeInterval, now: Date) -> Bool {
        guard let date = exposedRecommendationIds[videoId] else { return false }
        return now.timeIntervalSince(date) < interval
    }
}

/// Everything Smart Shuffle needs to keep across launches and devices.
public struct SmartShufflePortableState: Codable, Equatable, Sendable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var preferences: SmartShufflePreferences
    public var learned: SmartShuffleLearnedState
    public var updatedAt: Date

    public static let `default` = SmartShufflePortableState()

    public init(
        preferences: SmartShufflePreferences = .default,
        learned: SmartShuffleLearnedState = .empty,
        updatedAt: Date = .distantPast
    ) {
        schemaVersion = Self.schemaVersion
        self.preferences = preferences
        self.learned = learned
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.schemaVersion
        preferences = try c.decodeIfPresent(SmartShufflePreferences.self, forKey: .preferences) ?? .default
        learned = try c.decodeIfPresent(SmartShuffleLearnedState.self, forKey: .learned) ?? .empty
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
    }
}
