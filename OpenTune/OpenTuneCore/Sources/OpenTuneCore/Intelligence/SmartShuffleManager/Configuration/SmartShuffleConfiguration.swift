import Foundation

/// Ranking weights in one place. Components that have no data for a candidate
/// are removed from the denominator, so an un-analysed track is never punished
/// as if it had a bad BPM.
public struct SmartShuffleWeights: Hashable, Sendable {
    public var personalization: Double
    public var discoveryFit: Double
    public var context: Double
    public var audio: Double
    public var transition: Double
    public var rediscovery: Double
    public var freshness: Double
    public var repetition: Double
    public var diversity: Double
    public var exploration: Double

    public static let base = SmartShuffleWeights(
        personalization: 0.34,
        discoveryFit: 0.18,
        context: 0.10,
        audio: 0.10,
        transition: 0.10,
        rediscovery: 0.08,
        freshness: 0.05,
        repetition: 0.12,
        diversity: 0.16,
        exploration: 0.07
    )

    public init(
        personalization: Double,
        discoveryFit: Double,
        context: Double,
        audio: Double,
        transition: Double,
        rediscovery: Double,
        freshness: Double,
        repetition: Double,
        diversity: Double,
        exploration: Double
    ) {
        self.personalization = personalization
        self.discoveryFit = discoveryFit
        self.context = context
        self.audio = audio
        self.transition = transition
        self.rediscovery = rediscovery
        self.freshness = freshness
        self.repetition = repetition
        self.diversity = diversity
        self.exploration = exploration
    }

    /// A user who turns discovery up gets more discovery and less raw
    /// familiarity; turning transition compatibility down removes its weight
    /// instead of leaving it as a no-op term.
    public static func forPreferences(_ preferences: SmartShufflePreferences) -> SmartShuffleWeights {
        var weights = SmartShuffleWeights.base
        let discovery = preferences.discovery
        weights.discoveryFit = 0.12 + 0.16 * discovery
        weights.personalization = 0.40 - 0.10 * discovery
        weights.rediscovery = 0.02 + 0.14 * preferences.rediscovery
        weights.transition = 0.02 + 0.16 * preferences.transitionCompatibility
        weights.audio = 0.04 + 0.10 * preferences.transitionCompatibility
        weights.repetition = 0.08 + 0.12 * (1 - preferences.repetitionWindow / 72)
        weights.diversity = 0.10 + 0.04 * Double(max(preferences.artistDiversity, preferences.genreDiversity))
        return weights
    }
}

/// Small, explicit scheduling constants shared by the pipeline and the
/// diversity scheduler.
public enum SmartShuffleConfiguration {
    public static let maximumCandidatePool = 4_000
    public static let diversityLookahead = 12
    public static let coldStartPlayThreshold = 12
    public static let confidenceFullHistory = 10
    public static let explorationTemperature = 0.35
    public static let rediscoveryGap: TimeInterval = 30 * 86_400
    public static let recentlyAddedWindow: TimeInterval = 21 * 86_400
    public static let maxArtistShare = 0.4
    public static let maxGenreShare = 0.55
    public static let skipCooldownHours: Double = 18
    public static let lateNightStartHour = 22
    public static let lateNightEndHour = 5
    public static let recommendationExposureCooldown: TimeInterval = 10 * 86_400
    public static let measuredDiscoveryMinimumPlays = 30
}
