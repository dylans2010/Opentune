import Foundation
import MusicIntelligenceCXX

/// Dense, decaying, confidence-aware preference table.
///
/// One store per time horizon (short, long, episode). Keys are namespaced
/// strings such as `artist:radiohead`, `genre:shoegaze`, `song:<id>`,
/// `slot:t4-w6`. Engines are confined to `MusicIntelligence`'s actor.
final class UserPreferenceEngine {
    private var table: OpaquePointer
    private var keys: [String: Int32] = [:]
    private var names: [String] = []
    private let halfLife: Double
    private static let initialCapacity: Int32 = 2_048

    init(halfLife: TimeInterval) {
        self.halfLife = max(60, halfLife)
        table = mi_pref_create(Self.initialCapacity, halfLife)
    }

    deinit {
        mi_pref_destroy(table)
    }

    var dimensions: Int { names.count }
    var allKeys: [String] { names }

    func decay(to date: Date) {
        mi_pref_decay(table, date.timeIntervalSince1970)
    }

    func observe(_ key: String, reward: Double, weight: Double, at date: Date) {
        let index = slot(for: key)
        mi_pref_observe(table, index, Float(reward), Float(weight))
    }

    /// Decay-adjusted value in [0, 1]. Neutrally 0.5 when there is no evidence.
    func value(_ key: String) -> Double {
        guard let index = keys[key] else { return 0.5 }
        return Double(mi_pref_value(table, index))
    }

    func confidence(_ key: String) -> Double {
        guard let index = keys[key] else { return 0 }
        return Double(mi_pref_confidence(table, index))
    }

    /// Evidence-adjusted value: thin evidence pulls toward neutral.
    func adjustedValue(_ key: String) -> Double {
        let v = value(key)
        let c = confidence(key)
        return v * c + 0.5 * (1 - c)
    }

    func entries(limit: Int, minConfidence: Double = 0.02) -> [(key: String, value: Double, confidence: Double)] {
        var output: [(String, Double, Double)] = []
        for (index, name) in names.enumerated() {
            let confidence = Double(mi_pref_confidence(table, Int32(index)))
            guard confidence >= minConfidence else { continue }
            output.append((name, Double(mi_pref_value(table, Int32(index))), confidence))
        }
        output.sort { abs($0.1 - 0.5) > abs($1.1 - 0.5) }
        return Array(output.prefix(limit))
    }

    func remove(_ key: String) {
        guard let index = keys[key] else { return }
        mi_pref_reset(table, index)
    }

    func export() -> [(key: String, value: Double, confidence: Double)] {
        let count = names.count
        guard count > 0 else { return [] }
        var values = [Float](repeating: 0.5, count: count)
        var confidences = [Float](repeating: 0, count: count)
        mi_pref_export(table, &values, &confidences, Int32(values.count))
        return (0..<count).map { (names[$0], Double(values[$0]), Double(confidences[$0])) }
    }

    /// Drops every learned dimension. Used by "Clear all intelligence".
    func reset() {
        mi_pref_destroy(table)
        table = mi_pref_create(Self.initialCapacity, halfLife)
        keys.removeAll(keepingCapacity: true)
        names.removeAll(keepingCapacity: true)
    }

    func restore(_ entries: [(key: String, value: Double, confidence: Double)]) {
        for entry in entries { _ = slot(for: entry.key) }
        let count = names.count
        guard count > 0 else { return }
        var values = [Float](repeating: 0.5, count: count)
        var confidences = [Float](repeating: 0, count: count)
        for entry in entries {
            guard let index = keys[entry.key] else { continue }
            values[Int(index)] = Float(entry.value)
            confidences[Int(index)] = Float(entry.confidence)
        }
        mi_pref_import(table, values, confidences, Int32(count))
    }

    private func slot(for key: String) -> Int32 {
        if let index = keys[key] { return index }
        if names.count >= Int(Self.initialCapacity) { grow() }
        let index = Int32(names.count)
        keys[key] = index
        names.append(key)
        return index
    }

    private func grow() {
        let newCount = max(64, names.count * 2)
        var values = [Float](repeating: 0.5, count: names.count)
        var confidences = [Float](repeating: 0, count: names.count)
        mi_pref_export(table, &values, &confidences, Int32(values.count))
        mi_pref_destroy(table)
        table = mi_pref_create(Int32(newCount), halfLife)
        mi_pref_import(table, values, confidences, Int32(names.count))
    }
}

/// Long-horizon taste (weeks to months). Changes slowly and survives sessions.
final class LongTermLearningEngine {
    let preferences = UserPreferenceEngine(halfLife: 120 * 86_400)
    func observe(_ key: String, reward: Double, weight: Double, at date: Date) {
        preferences.decay(to: date)
        preferences.observe(key, reward: reward, weight: weight * 0.6, at: date)
    }
}

/// Short-horizon taste (this week). Drives "what fits right now".
final class ShortTermLearningEngine {
    let preferences = UserPreferenceEngine(halfLife: 36 * 3_600)
    func observe(_ key: String, reward: Double, weight: Double, at date: Date) {
        preferences.decay(to: date)
        preferences.observe(key, reward: reward, weight: weight, at: date)
    }
}

/// Online linear model over ranking features, updated from real feedback only.
final class OnlineLearningEngine {
    static let featureNames = [
        "bias", "pref", "short", "context", "similarity", "artist", "genre",
        "novelty", "familiarity", "momentum", "exploration", "confidence",
        "taste", "profile", "bandit", "transition",
    ]
    private var weights: [Float]
    private(set) var updates = 0

    // The four personalisation features start at zero: their explicit terms in
    // `RankingIntelligenceEngine` already carry the signal, and the online model
    // learns their weights from real feedback instead of double counting.
    init(weights: [Float] = [0.0, 0.9, 0.7, 0.4, 0.8, 0.5, 0.4, 0.15, 0.2, 0.3, 0.1, 0.2, 0.0, 0.0, 0.0, 0.0]) {
        var normalized = weights
        if normalized.count != Self.featureNames.count {
            normalized = [Float](repeating: 0.1, count: Self.featureNames.count)
        }
        self.weights = normalized
    }

    func predict(_ features: [Float]) -> Double {
        guard features.count == weights.count else { return 0.5 }
        return Double(mi_logistic_predict(weights, features, Int32(features.count)))
    }

    func learn(features: [Float], label: Double, learningRate: Float = 0.06) {
        guard features.count == weights.count else { return }
        mi_logistic_step(&weights, features, Int32(features.count), Float(label), learningRate, 0.001)
        updates += 1
    }

    func snapshot() -> [String: Double] {
        Dictionary(uniqueKeysWithValues: zip(Self.featureNames, weights.map(Double.init)))
    }

    func restore(_ stored: [String: Double]) {
        for (index, name) in Self.featureNames.enumerated() {
            if let value = stored[name] { weights[index] = Float(value) }
        }
    }
}

/// Translates events into rewards. Technical interruptions never teach taste.
final class FeedbackLearningEngine {
    struct Observation {
        var songKey: String?
        var artistKey: String?
        var genreKey: String?
        var albumKey: String?
        var reward: Double
        var weight: Double
        var isNegative: Bool
    }

    func observation(for event: MIEvent) -> Observation? {
        guard event.isLearnable, let reward = event.reward else { return nil }
        let weight: Double
        switch event.kind {
        case .liked, .unliked, .libraryAdded, .libraryRemoved, .downloaded, .downloadRemoved:
            weight = 1.0
        case .playbackCompleted, .replayImmediate, .sectionRepeated:
            weight = 0.9
        case .playbackSkippedEarly:
            weight = 0.45
        case .playbackSkippedLate:
            weight = 0.3
        case .recommendationSelected, .searchResultPlayed, .searchResultSaved:
            weight = 0.7
        case .recommendationDismissed:
            weight = 0.8
        default:
            weight = 0.35
        }
        // A skip after a long listen is ambiguous, not proof of dislike.
        if event.kind == .playbackSkippedLate, event.strength >= 0.6 { return nil }
        return Observation(
            songKey: event.itemID.map { "song:\($0)" },
            artistKey: event.artistKey.map { "artist:\($0)" },
            genreKey: event.genreKey.map { "genre:\($0)" },
            albumKey: event.albumID.map { "album:\($0)" },
            reward: reward,
            weight: weight * event.confidence,
            isNegative: event.isNegative
        )
    }
}

/// Detects genuine taste shifts instead of noise.
final class PreferenceEvolutionEngine {
    private var baselineRewards: [Double] = []
    private var recentRewards: [Double] = []
    private(set) var drift: Double = 0
    private(set) var lastDriftDate = Date.distantPast

    func record(reward: Double, weight: Double) {
        guard weight > 0.1 else { return }
        recentRewards.append(reward)
        if recentRewards.count > 60 { recentRewards.removeFirst(recentRewards.count - 60) }
    }

    func update(now: Date = Date()) -> Double {
        guard recentRewards.count >= 18 else { return drift }
        guard now.timeIntervalSince(lastDriftDate) > 3_600 else { return drift }
        let recent = Array(recentRewards.suffix(18))
        baselineRewards.append(contentsOf: recent)
        if baselineRewards.count > 400 { baselineRewards.removeFirst(baselineRewards.count - 400) }
        let recent32 = recent.map(Float.init)
        let baseline32 = baselineRewards.map(Float.init)
        drift = Double(mi_kern_drift(recent32, Int32(recent32.count), baseline32, Int32(baseline32.count)))
        lastDriftDate = now
        return drift
    }

    var isDrifting: Bool { drift >= 1.4 }
}

/// Combines both horizons into one confidence read-out.
final class PreferenceConfidenceEngine {
    func confidence(long: Double, short: Double) -> Double {
        min(1, max(0, 0.65 * long + 0.35 * short))
    }

    func blend(long: Double, short: Double, contextWeight: Double) -> Double {
        let cw = min(0.6, max(0, contextWeight))
        return (1 - cw) * long + cw * short
    }
}
