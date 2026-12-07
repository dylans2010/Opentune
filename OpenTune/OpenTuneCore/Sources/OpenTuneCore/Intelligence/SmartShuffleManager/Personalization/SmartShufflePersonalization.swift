import Foundation

/// Personalized preference scoring. It consumes Music Memory (the only learned
/// preference store) and, when the app was able to ask RecommendationKit for
/// this song, the package's own score. It never invents history.
public enum SmartShufflePersonalization {
    public struct Result: Sendable {
        public var score: Double
        public var confidence: Double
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

        let memoryConfidence = min(1, Double(history) / Double(SmartShuffleConfiguration.confidenceFullHistory))
        switch (memory, recommendation) {
        case let (memory?, rec?):
            let blended = memory * 0.6 + rec.clamped01 * 0.4
            let confidence = min(1, max(memoryConfidence, signals.recommendationConfidence))
            return Result(score: neutralBlend(blended, confidence: confidence), confidence: confidence, isColdStart: confidence < 0.25)
        case let (memory?, nil):
            return Result(score: neutralBlend(memory, confidence: memoryConfidence), confidence: memoryConfidence, isColdStart: memoryConfidence < 0.25)
        case let (nil, rec?):
            let confidence = signals.recommendationConfidence.clamped01
            return Result(score: neutralBlend(rec.clamped01, confidence: confidence), confidence: confidence, isColdStart: confidence < 0.25)
        case (nil, nil):
            // No learned signal for this song at all: start neutral.
            return Result(score: 0.5, confidence: 0, isColdStart: true)
        }
    }

    /// With little evidence the score is pulled toward neutral; a track played
    /// twice does not get the same weight as one played forty times.
    private static func neutralBlend(_ value: Double, confidence: Double) -> Double {
        let c = confidence.clamped01
        return (0.5 + (value - 0.5) * (0.35 + 0.65 * c)).clamped01
    }

    /// How much this song matches the listener's current discovery preference.
    /// 0.5 discovery wants a mix; 1.0 wants unfamiliar music; 0 wants comfort.
    public static func discoveryFit(_ candidate: SmartShuffleCandidate, discovery: Double) -> Double {
        let signals = candidate.signals
        let familiarity = signals.familiarity
        let novelty = 1 - familiarity
        var fit = 1 - abs(novelty - discovery.clamped01)
        if signals.isLiked, discovery < 0.7 {
            // A favourite is still a favourite at higher discovery settings.
            fit = max(fit, 0.62)
        }
        if signals.feedback < 0 { fit *= 0.7 }
        return fit.clamped01
    }

    /// Rule-based rediscovery value: music the listener once liked enough to
    /// play repeatedly and has not touched for a long time.
    public static func rediscovery(_ candidate: SmartShuffleCandidate, now: Date) -> Double {
        let signals = candidate.signals
        guard let lastPlayed = signals.lastPlayedAt else {
            // Never played but present in the library is a mild rediscovery
            // candidate, worth less than a proven favourite.
            return signals.plays == 0 ? 0.35 : 0
        }
        let gap = now.timeIntervalSince(lastPlayed)
        guard gap >= SmartShuffleConfiguration.rediscoveryGap else { return 0 }
        let history = min(1, Double(signals.plays + signals.completions) / 6)
        let months = min(1, gap / (180 * 86_400))
        var value = 0.3 + 0.5 * history + 0.2 * months
        if signals.feedback < 0 { value *= 0.2 }
        if signals.skips > max(2, signals.completions) { value *= 0.5 }
        return value.clamped01
    }
}
