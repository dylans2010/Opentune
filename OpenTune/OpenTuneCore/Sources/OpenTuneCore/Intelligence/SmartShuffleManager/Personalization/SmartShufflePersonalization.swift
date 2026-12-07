import Foundation

/// Personalized preference scoring. It consumes Music Memory (the only learned
/// preference store) and, when the app was able to ask RecommendationKit for
/// this song, the package's own score. It never invents history.
public enum SmartShufflePersonalization {
    public struct Result: Sendable {
        public var score: Double
        public var confidence: Double
        public var engagement: Double
        public var isColdStart: Bool
    }

    public static func score(
        _ candidate: SmartShuffleCandidate,
        request: SmartShuffleRequest
    ) -> Result {
        let signals = candidate.signals
        let memory = signals.memoryPreference
        let recommendation = signals.recommendationScore
        let history = signals.historyCount
        let engagement = engagement(candidate)

        let memoryConfidence = min(1, Double(history) / Double(SmartShuffleConfiguration.confidenceFullHistory))
        switch (memory, recommendation) {
        case let (memory?, rec?):
            let blended: Double
            if let engagement {
                blended = memory * 0.5 + rec.clamped01 * 0.3 + engagement * 0.2
            } else {
                blended = memory * 0.6 + rec.clamped01 * 0.4
            }
            let confidence = min(1, max(memoryConfidence, signals.recommendationConfidence))
            return Result(score: neutralBlend(blended, confidence: confidence), confidence: confidence, engagement: engagement ?? 0.5, isColdStart: confidence < 0.25)
        case let (memory?, nil):
            let blended = engagement.map { memory * 0.75 + $0 * 0.25 } ?? memory
            return Result(score: neutralBlend(blended, confidence: memoryConfidence), confidence: memoryConfidence, engagement: engagement ?? 0.5, isColdStart: memoryConfidence < 0.25)
        case let (nil, rec?):
            let blended = engagement.map { rec.clamped01 * 0.8 + $0 * 0.2 } ?? rec.clamped01
            let confidence = signals.recommendationConfidence.clamped01
            return Result(score: neutralBlend(blended, confidence: confidence), confidence: confidence, engagement: engagement ?? 0.5, isColdStart: confidence < 0.25)
        case (nil, nil):
            if let engagement {
                let confidence = min(1, Double(history) / Double(SmartShuffleConfiguration.confidenceFullHistory))
                return Result(score: neutralBlend(engagement, confidence: confidence), confidence: confidence, engagement: engagement, isColdStart: confidence < 0.25)
            }
            if signals.isLiked {
                return Result(score: 0.68, confidence: 0.35, engagement: 0.5, isColdStart: false)
            }
            // No learned signal for this song at all: start neutral.
            return Result(score: 0.5, confidence: 0, engagement: 0.5, isColdStart: true)
        }
    }

    /// With little evidence the score is pulled toward neutral; a track played
    /// twice does not get the same weight as one played forty times.
    private static func neutralBlend(_ value: Double, confidence: Double) -> Double {
        let c = confidence.clamped01
        return (0.5 + (value - 0.5) * (0.35 + 0.65 * c)).clamped01
    }

    public static func engagement(_ candidate: SmartShuffleCandidate) -> Double? {
        let signals = candidate.signals
        guard signals.plays > 0 || signals.skips > 0 else { return nil }
        guard signals.completions > 0 || signals.skips > 0 || signals.listenedMs > 0 || signals.repeats > 0 else {
            return nil
        }
        let completion = signals.completionRate
        let notSkipped = 1 - signals.skipRate
        let listened = signals.averageListenFraction(durationMs: candidate.song.durationMs) ?? completion
        let replayed = min(1, Double(signals.repeats) / 3)
        return (0.35 * completion + 0.25 * notSkipped + 0.25 * listened + 0.15 * replayed).clamped01
    }

    /// How much this song matches the listener's current discovery preference.
    /// 0.5 discovery wants a mix; 1.0 wants unfamiliar music; 0 wants comfort.
    public static func discoveryFit(_ candidate: SmartShuffleCandidate, discovery: Double) -> Double {
        let signals = candidate.signals
        let familiarity = signals.familiarity
        let novelty = 1 - familiarity
        var fit = 1 - abs(novelty - discovery.clamped01)
        if signals.isLiked, discovery < 0.7 {
            fit = max(fit, 0.62)
        }
        if signals.feedback < 0 { fit *= 0.7 }
        return fit.clamped01
    }

    /// Rule-based rediscovery value: music the listener once liked enough to
    /// play repeatedly and has not touched for a long time.
    public static func rediscovery(_ candidate: SmartShuffleCandidate, now: Date) -> Double {
        let signals = candidate.signals
        if let addedAt = signals.addedAt,
           now.timeIntervalSince(addedAt) >= 0,
           now.timeIntervalSince(addedAt) < SmartShuffleConfiguration.recentlyAddedWindow {
            return 0
        }
        guard let lastPlayed = signals.lastPlayedAt else {
            return signals.plays == 0 ? 0.35 : 0
        }
        let gap = now.timeIntervalSince(lastPlayed)
        guard gap >= SmartShuffleConfiguration.rediscoveryGap else { return 0 }
        let history = min(1, Double(signals.plays + signals.completions) / 6)
        let months = min(1, gap / (180 * 86_400))
        var value = 0.3 + 0.5 * history + 0.2 * months
        if signals.plays > 0 {
            value *= 0.6 + 0.4 * signals.completionRate
        }
        if signals.feedback < 0 { value *= 0.2 }
        if signals.skips > max(2, signals.completions) { value *= 0.5 }
        if signals.rediscoveredAt != nil { value *= 0.85 }
        return value.clamped01
    }

    public static func freshness(_ candidate: SmartShuffleCandidate, now: Date) -> Double? {
        let signals = candidate.signals
        guard let addedAt = signals.addedAt else { return nil }
        guard signals.plays == 0, signals.skips == 0, signals.feedback >= 0 else { return nil }
        let age = now.timeIntervalSince(addedAt)
        guard age >= 0, age < SmartShuffleConfiguration.recentlyAddedWindow else { return nil }
        let recency = 1 - age / SmartShuffleConfiguration.recentlyAddedWindow
        return (0.3 + 0.4 * recency).clamped01
    }
}
