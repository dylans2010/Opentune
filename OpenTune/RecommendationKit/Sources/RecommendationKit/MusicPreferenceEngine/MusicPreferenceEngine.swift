import Foundation

public enum PreferenceTimescale: String, Codable, Hashable, Sendable, CaseIterable {
    case immediate
    case session
    case recent
    case recurring
    case longTerm
}

/// Reads a preference at several timescales and merges them, so a single
/// session cannot permanently overwrite established taste and an old
/// favourite still counts when it is genuinely relevant.
public enum MusicPreferenceEngine {
    public struct Preference: Hashable, Sendable {
        public var value: Double
        public var confidence: Double
        public var timescales: [PreferenceTimescale: Double]

        public init(value: Double, confidence: Double, timescales: [PreferenceTimescale: Double]) {
            self.value = value.isFinite ? AffinityMath.clamp(value, -1, 1) : 0
            self.confidence = confidence.isFinite ? AffinityMath.clamp(confidence, 0, 1) : 0
            self.timescales = timescales
        }
    }

    public static func preference(
        scope: BehaviorScope,
        key: String,
        profile: UserMusicProfile,
        events: [ListeningEvent] = [],
        now: Date = Date()
    ) -> Preference {
        guard !key.isEmpty else { return Preference(value: 0, confidence: 0, timescales: [:]) }
        var values: [PreferenceTimescale: Double] = [:]

        let table = profile.affinityTable(for: scope)
        let longTerm = table.value(for: key, at: now)
        let longTermConfidence = table.confidence(for: key, at: now)
        values[.longTerm] = longTerm
        values[.recurring] = longTerm

        let recentWindow = events.filter { now.timeIntervalSince($0.occurredAt) <= 14 * 86_400 }
        let recentSignals = recentWindow
            .flatMap { BehaviorSignalExtractor.signals(for: $0) }
            .filter { $0.scope == scope && $0.key == key && $0.reliable }
        let recentMean = AffinityMath.weightedMean(
            recentSignals.map { (value: $0.target, weight: $0.weight) }
        )
        values[.recent] = recentMean ?? 0

        let sessionWindow = recentWindow.filter { now.timeIntervalSince($0.occurredAt) <= 2 * 3_600 }
        let sessionSignals = sessionWindow
            .flatMap { BehaviorSignalExtractor.signals(for: $0) }
            .filter { $0.scope == scope && $0.key == key && $0.reliable }
        let sessionMean = AffinityMath.weightedMean(
            sessionSignals.map { (value: $0.target, weight: $0.weight) }
        )
        values[.session] = sessionMean ?? 0
        values[.immediate] = sessionSignals.last?.target ?? 0

        let merged = AffinityMath.weightedMean([
            (value: longTerm, weight: 0.40 * max(0.2, longTermConfidence)),
            (value: recentMean ?? 0, weight: recentMean == nil ? 0 : 0.35),
            (value: sessionMean ?? 0, weight: sessionMean == nil ? 0 : 0.15),
            (value: sessionSignals.last?.target ?? 0, weight: sessionSignals.isEmpty ? 0 : 0.10),
        ]) ?? longTerm

        let confidence = AffinityMath.clamp(
            longTermConfidence * 0.6
                + (sessionMean == nil ? 0 : 0.2)
                + (recentMean == nil ? 0 : 0.2),
            0, 1
        )
        return Preference(value: merged, confidence: confidence, timescales: values)
    }
}
