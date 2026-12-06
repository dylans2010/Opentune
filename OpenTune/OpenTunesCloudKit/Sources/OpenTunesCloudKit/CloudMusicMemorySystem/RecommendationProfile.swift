import Foundation

/// Portable RecommendationKit intelligence.
///
/// Only values that mean the same thing on every platform are stored here:
/// affinity maps, ranking weights, exposure history and the event checkpoint
/// that produced them. Native, device-bound model artifacts are never
/// uploaded; they are rebuilt from this state on the destination device.
public struct RecommendationProfile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var accountID: OpenTunesUserID
    public var revision: Int64
    public var updatedAt: Date
    public var rankingWeights: [String: Double]
    public var genreAffinities: [String: LearnedAffinity]
    public var moodAffinities: [String: LearnedAffinity]
    public var explorationPreference: Double
    public var noveltyPreference: Double
    public var energyPreference: Double
    public var recommendationHistory: [String]
    public var recentExposures: [String]
    public var acceptedRecommendations: Int
    public var rejectedRecommendations: Int
    public var eventCheckpoint: String?
    public var processedEventIDs: [String]

    public init(
        schemaVersion: Int = RecommendationProfile.currentSchemaVersion,
        accountID: OpenTunesUserID,
        revision: Int64 = 0,
        updatedAt: Date = Date(),
        rankingWeights: [String: Double] = [:],
        genreAffinities: [String: LearnedAffinity] = [:],
        moodAffinities: [String: LearnedAffinity] = [:],
        explorationPreference: Double = 0.5,
        noveltyPreference: Double = 0.5,
        energyPreference: Double = 0.5,
        recommendationHistory: [String] = [],
        recentExposures: [String] = [],
        acceptedRecommendations: Int = 0,
        rejectedRecommendations: Int = 0,
        eventCheckpoint: String? = nil,
        processedEventIDs: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.accountID = accountID
        self.revision = revision
        self.updatedAt = updatedAt
        self.rankingWeights = rankingWeights
        self.genreAffinities = genreAffinities
        self.moodAffinities = moodAffinities
        self.explorationPreference = explorationPreference
        self.noveltyPreference = noveltyPreference
        self.energyPreference = energyPreference
        self.recommendationHistory = recommendationHistory
        self.recentExposures = recentExposures
        self.acceptedRecommendations = acceptedRecommendations
        self.rejectedRecommendations = rejectedRecommendations
        self.eventCheckpoint = eventCheckpoint
        self.processedEventIDs = processedEventIDs
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, accountID, revision, updatedAt, rankingWeights
        case genreAffinities, moodAffinities, explorationPreference, noveltyPreference
        case energyPreference, recommendationHistory, recentExposures
        case acceptedRecommendations, rejectedRecommendations, eventCheckpoint, processedEventIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        accountID = try c.decode(OpenTunesUserID.self, forKey: .accountID)
        revision = try c.decodeIfPresent(Int64.self, forKey: .revision) ?? 0
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        rankingWeights = try c.decodeIfPresent([String: Double].self, forKey: .rankingWeights) ?? [:]
        genreAffinities = try c.decodeIfPresent([String: LearnedAffinity].self, forKey: .genreAffinities) ?? [:]
        moodAffinities = try c.decodeIfPresent([String: LearnedAffinity].self, forKey: .moodAffinities) ?? [:]
        explorationPreference = try c.decodeIfPresent(Double.self, forKey: .explorationPreference) ?? 0.5
        noveltyPreference = try c.decodeIfPresent(Double.self, forKey: .noveltyPreference) ?? 0.5
        energyPreference = try c.decodeIfPresent(Double.self, forKey: .energyPreference) ?? 0.5
        recommendationHistory = try c.decodeIfPresent([String].self, forKey: .recommendationHistory) ?? []
        recentExposures = try c.decodeIfPresent([String].self, forKey: .recentExposures) ?? []
        acceptedRecommendations = try c.decodeIfPresent(Int.self, forKey: .acceptedRecommendations) ?? 0
        rejectedRecommendations = try c.decodeIfPresent(Int.self, forKey: .rejectedRecommendations) ?? 0
        eventCheckpoint = try c.decodeIfPresent(String.self, forKey: .eventCheckpoint)
        processedEventIDs = try c.decodeIfPresent([String].self, forKey: .processedEventIDs) ?? []
    }

    /// Merges two portable profiles without discarding newer evidence.
    public static func merge(current: RecommendationProfile, incoming: RecommendationProfile) -> RecommendationProfile {
        guard current.accountID == incoming.accountID else { return current }
        var merged = current.revision >= incoming.revision ? current : incoming
        let other = current.revision >= incoming.revision ? incoming : current

        for (key, value) in other.rankingWeights where merged.rankingWeights[key] == nil {
            merged.rankingWeights[key] = value
        }
        merged.genreAffinities = MusicMemoryProfileMergeSupport.mergeAffinities(merged.genreAffinities, other.genreAffinities)
        merged.moodAffinities = MusicMemoryProfileMergeSupport.mergeAffinities(merged.moodAffinities, other.moodAffinities)
        merged.acceptedRecommendations = max(current.acceptedRecommendations, incoming.acceptedRecommendations)
        merged.rejectedRecommendations = max(current.rejectedRecommendations, incoming.rejectedRecommendations)
        merged.processedEventIDs = Array(Set(current.processedEventIDs).union(incoming.processedEventIDs)).sorted()
        merged.recommendationHistory = boundedUnion(merged.recommendationHistory, other.recommendationHistory, limit: 500)
        merged.recentExposures = boundedUnion(merged.recentExposures, other.recentExposures, limit: 200)
        merged.eventCheckpoint = [current.eventCheckpoint, incoming.eventCheckpoint].compactMap { $0 }.max()
        merged.updatedAt = max(current.updatedAt, incoming.updatedAt)
        merged.revision = max(current.revision, incoming.revision)
        return merged
    }

    private static func boundedUnion(_ lhs: [String], _ rhs: [String], limit: Int) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in lhs + rhs where seen.insert(value).inserted {
            result.append(value)
        }
        return Array(result.suffix(limit))
    }
}

enum MusicMemoryProfileMergeSupport {
    static func mergeAffinities(
        _ lhs: [String: LearnedAffinity],
        _ rhs: [String: LearnedAffinity]
    ) -> [String: LearnedAffinity] {
        var result = lhs
        for (key, incoming) in rhs {
            guard let existing = result[key] else {
                result[key] = incoming
                continue
            }
            let total = existing.observations + incoming.observations
            guard total > 0 else {
                result[key] = incoming.updatedAt >= existing.updatedAt ? incoming : existing
                continue
            }
            let score = ((existing.score * Double(existing.observations))
                + (incoming.score * Double(incoming.observations))) / Double(total)
            result[key] = LearnedAffinity(
                score: score,
                observations: total,
                updatedAt: max(existing.updatedAt, incoming.updatedAt)
            )
        }
        return result
    }
}
