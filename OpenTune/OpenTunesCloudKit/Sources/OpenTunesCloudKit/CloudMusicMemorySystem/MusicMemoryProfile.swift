import Foundation

/// One learned affinity with its evidence count.
public struct LearnedAffinity: Codable, Hashable, Sendable {
    public var score: Double
    public var observations: Int
    public var updatedAt: Date

    public init(score: Double, observations: Int, updatedAt: Date = Date()) {
        self.score = max(-1, min(1, score))
        self.observations = max(0, observations)
        self.updatedAt = updatedAt
    }
}

/// The portable, account-wide Music Memory profile.
///
/// This is the underlying learned state — affinities, counts, instructions and
/// contextual associations — not a list of recommendations, so a new device
/// can continue from the established profile instead of retraining.
public struct MusicMemoryProfile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var accountID: OpenTunesUserID
    public var revision: Int64
    public var updatedAt: Date
    public var artistAffinities: [String: LearnedAffinity]
    public var songAffinities: [String: LearnedAffinity]
    public var genreAffinities: [String: LearnedAffinity]
    public var skipCounts: [String: Int]
    public var replayCounts: [String: Int]
    public var completionCounts: [String: Int]
    public var forgottenFavorites: Set<String>
    public var explicitInstructions: [String]
    public var lastProcessedEventID: String?
    public var lastProcessedEventDate: Date?

    public init(
        schemaVersion: Int = MusicMemoryProfile.currentSchemaVersion,
        accountID: OpenTunesUserID,
        revision: Int64 = 0,
        updatedAt: Date = Date(),
        artistAffinities: [String: LearnedAffinity] = [:],
        songAffinities: [String: LearnedAffinity] = [:],
        genreAffinities: [String: LearnedAffinity] = [:],
        skipCounts: [String: Int] = [:],
        replayCounts: [String: Int] = [:],
        completionCounts: [String: Int] = [:],
        forgottenFavorites: Set<String> = [],
        explicitInstructions: [String] = [],
        lastProcessedEventID: String? = nil,
        lastProcessedEventDate: Date? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.accountID = accountID
        self.revision = revision
        self.updatedAt = updatedAt
        self.artistAffinities = artistAffinities
        self.songAffinities = songAffinities
        self.genreAffinities = genreAffinities
        self.skipCounts = skipCounts
        self.replayCounts = replayCounts
        self.completionCounts = completionCounts
        self.forgottenFavorites = forgottenFavorites
        self.explicitInstructions = explicitInstructions
        self.lastProcessedEventID = lastProcessedEventID
        self.lastProcessedEventDate = lastProcessedEventDate
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, accountID, revision, updatedAt
        case artistAffinities, songAffinities, genreAffinities
        case skipCounts, replayCounts, completionCounts
        case forgottenFavorites, explicitInstructions
        case lastProcessedEventID, lastProcessedEventDate
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        accountID = try c.decode(OpenTunesUserID.self, forKey: .accountID)
        revision = try c.decodeIfPresent(Int64.self, forKey: .revision) ?? 0
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        artistAffinities = try c.decodeIfPresent([String: LearnedAffinity].self, forKey: .artistAffinities) ?? [:]
        songAffinities = try c.decodeIfPresent([String: LearnedAffinity].self, forKey: .songAffinities) ?? [:]
        genreAffinities = try c.decodeIfPresent([String: LearnedAffinity].self, forKey: .genreAffinities) ?? [:]
        skipCounts = try c.decodeIfPresent([String: Int].self, forKey: .skipCounts) ?? [:]
        replayCounts = try c.decodeIfPresent([String: Int].self, forKey: .replayCounts) ?? [:]
        completionCounts = try c.decodeIfPresent([String: Int].self, forKey: .completionCounts) ?? [:]
        forgottenFavorites = Set(try c.decodeIfPresent([String].self, forKey: .forgottenFavorites) ?? [])
        explicitInstructions = try c.decodeIfPresent([String].self, forKey: .explicitInstructions) ?? []
        lastProcessedEventID = try c.decodeIfPresent(String.self, forKey: .lastProcessedEventID)
        lastProcessedEventDate = try c.decodeIfPresent(Date.self, forKey: .lastProcessedEventDate)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(accountID, forKey: .accountID)
        try c.encode(revision, forKey: .revision)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(artistAffinities, forKey: .artistAffinities)
        try c.encode(songAffinities, forKey: .songAffinities)
        try c.encode(genreAffinities, forKey: .genreAffinities)
        try c.encode(skipCounts, forKey: .skipCounts)
        try c.encode(replayCounts, forKey: .replayCounts)
        try c.encode(completionCounts, forKey: .completionCounts)
        try c.encode(forgottenFavorites.sorted(), forKey: .forgottenFavorites)
        try c.encode(explicitInstructions, forKey: .explicitInstructions)
        try c.encodeIfPresent(lastProcessedEventID, forKey: .lastProcessedEventID)
        try c.encodeIfPresent(lastProcessedEventDate, forKey: .lastProcessedEventDate)
    }

    /// Merges two profiles from different devices.
    ///
    /// Affinities are combined as observation-weighted means, counts are
    /// summed by their evidence, and a newer explicit instruction list wins.
    /// An empty local profile can never erase an established cloud profile.
    public static func merge(current: MusicMemoryProfile, incoming: MusicMemoryProfile) -> MusicMemoryProfile {
        guard current.accountID == incoming.accountID else { return current }

        var merged = current
        merged.schemaVersion = max(current.schemaVersion, incoming.schemaVersion)
        merged.revision = max(current.revision, incoming.revision)

        merged.artistAffinities = mergeAffinities(current.artistAffinities, incoming.artistAffinities)
        merged.songAffinities = mergeAffinities(current.songAffinities, incoming.songAffinities)
        merged.genreAffinities = mergeAffinities(current.genreAffinities, incoming.genreAffinities)
        merged.skipCounts = mergeCounts(current.skipCounts, incoming.skipCounts)
        merged.replayCounts = mergeCounts(current.replayCounts, incoming.replayCounts)
        merged.completionCounts = mergeCounts(current.completionCounts, incoming.completionCounts)
        merged.forgottenFavorites = current.forgottenFavorites.union(incoming.forgottenFavorites)

        if incoming.updatedAt >= current.updatedAt, !incoming.explicitInstructions.isEmpty {
            merged.explicitInstructions = incoming.explicitInstructions
        } else if merged.explicitInstructions.isEmpty {
            merged.explicitInstructions = current.explicitInstructions
        }

        if let incomingDate = incoming.lastProcessedEventDate {
            if let currentDate = current.lastProcessedEventDate {
                if incomingDate > currentDate {
                    merged.lastProcessedEventID = incoming.lastProcessedEventID
                    merged.lastProcessedEventDate = incomingDate
                }
            } else {
                merged.lastProcessedEventID = incoming.lastProcessedEventID
                merged.lastProcessedEventDate = incomingDate
            }
        }

        merged.updatedAt = max(current.updatedAt, incoming.updatedAt)
        return merged
    }

    /// Applies local listening evidence to the profile.
    public mutating func recordListening(
        songID: String?,
        artistID: String?,
        completed: Bool,
        skipped: Bool,
        replayed: Bool,
        occurredAt: Date = Date()
    ) {
        if let songID {
            if completed { completionCounts[songID, default: 0] += 1 }
            if skipped { skipCounts[songID, default: 0] += 1 }
            if replayed { replayCounts[songID, default: 0] += 1 }
            let delta = completed ? 0.05 : (skipped ? -0.04 : 0.01)
            songAffinities[songID] = Self.updated(
                existing: songAffinities[songID],
                delta: delta,
                at: occurredAt
            )
        }
        if let artistID {
            let delta: Double = skipped ? -0.02 : (completed ? 0.03 : 0.01)
            artistAffinities[artistID] = Self.updated(
                existing: artistAffinities[artistID],
                delta: delta,
                at: occurredAt
            )
        }
        updatedAt = max(updatedAt, occurredAt)
        revision = max(revision, Int64(occurredAt.timeIntervalSince1970))
    }

    private static func updated(
        existing: LearnedAffinity?,
        delta: Double,
        at date: Date
    ) -> LearnedAffinity {
        let current = existing ?? LearnedAffinity(score: 0, observations: 0, updatedAt: date)
        let observations = current.observations + 1
        let score = ((current.score * Double(current.observations)) + delta) / Double(observations)
        return LearnedAffinity(score: score, observations: observations, updatedAt: date)
    }

    private static func mergeAffinities(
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

    private static func mergeCounts(_ lhs: [String: Int], _ rhs: [String: Int]) -> [String: Int] {
        var result = lhs
        for (key, value) in rhs {
            result[key] = max(result[key] ?? 0, value)
        }
        return result
    }
}
