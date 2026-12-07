import Foundation

/// Lightweight, in-memory counters for support and diagnostics. They describe
/// what this launch actually did; they are never shown as listening data.
public struct SmartShuffleDiagnostics: Codable, Equatable, Sendable {
    public var queueBuilds: Int
    public var coldStartBuilds: Int
    public var sessionStarts: Int
    public var rankedCandidates: Int
    public var excludedCandidates: Int
    public var recommendationInsertions: Int
    public var rediscoverySelections: Int
    public var freshSelections: Int
    public var highEngagementSelections: Int
    public var feedbackEvents: Int
    public var skips: Int
    public var completions: Int
    public var lastBuildDurationMs: Double
    public var lastBuildAt: Date?

    public init(
        queueBuilds: Int = 0,
        coldStartBuilds: Int = 0,
        sessionStarts: Int = 0,
        rankedCandidates: Int = 0,
        excludedCandidates: Int = 0,
        recommendationInsertions: Int = 0,
        rediscoverySelections: Int = 0,
        freshSelections: Int = 0,
        highEngagementSelections: Int = 0,
        feedbackEvents: Int = 0,
        skips: Int = 0,
        completions: Int = 0,
        lastBuildDurationMs: Double = 0,
        lastBuildAt: Date? = nil
    ) {
        self.queueBuilds = queueBuilds
        self.coldStartBuilds = coldStartBuilds
        self.sessionStarts = sessionStarts
        self.rankedCandidates = rankedCandidates
        self.excludedCandidates = excludedCandidates
        self.recommendationInsertions = recommendationInsertions
        self.rediscoverySelections = rediscoverySelections
        self.freshSelections = freshSelections
        self.highEngagementSelections = highEngagementSelections
        self.feedbackEvents = feedbackEvents
        self.skips = skips
        self.completions = completions
        self.lastBuildDurationMs = lastBuildDurationMs
        self.lastBuildAt = lastBuildAt
    }

    public mutating func recordBuild(
        result: SmartShuffleResult,
        at date: Date,
        durationMs: Double
    ) {
        queueBuilds += 1
        if result.coldStart { coldStartBuilds += 1 }
        rankedCandidates += result.ranked.count
        excludedCandidates += result.excludedCount
        recommendationInsertions += result.ranked.filter { $0.candidate.origin == .recommendation }.count
        rediscoverySelections += result.ranked.filter { $0.candidate.origin == .rediscovery }.count
        freshSelections += result.ranked.filter { ($0.score.freshness ?? 0) > 0.5 }.count
        highEngagementSelections += result.ranked.filter { $0.score.engagement > 0.7 }.count
        lastBuildDurationMs = durationMs
        lastBuildAt = date
    }

    public mutating func recordFeedback(_ kind: SmartShuffleFeedbackKind) {
        feedbackEvents += 1
        switch kind {
        case .skipped, .earlySkipped: skips += 1
        case .completed: completions += 1
        default: break
        }
    }

    /// A short, factual description for the diagnostics screen.
    public func summary() -> String {
        guard queueBuilds > 0 else { return "No Smart Shuffle queues built yet." }
        let average = lastBuildDurationMs
        return "\(queueBuilds) queues • \(rankedCandidates) candidates scored • \(excludedCandidates) filtered • last build \(String(format: "%.1f", average)) ms"
    }
}
