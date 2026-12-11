import Foundation
import MusicIntelligenceCXX

/// Per-listener latent taste vector.
///
/// The vector is learned in C from this device's own events only. Item vectors
/// come from the local metadata embedding, so the model never needs a server,
/// a shared profile or another listener's data.
final class TasteVectorEngine {
    static let dimensions = MusicEmbeddingEngine.dimensions

    private var model: OpaquePointer?

    init() {
        model = mi_taste_create(Int32(Self.dimensions), 0.35, 0.0004)
    }

    deinit {
        if let model { mi_taste_destroy(model) }
    }

    func observe(_ item: MIMusicItem, reward: Double, weight: Double, embedding: MusicEmbeddingEngine) {
        guard let model, weight > 0.01 else { return }
        var vector = embedding.embed(item)
        mi_taste_observe(model, &vector, Float(reward), Float(weight))
    }

    func score(_ item: MIMusicItem, embedding: MusicEmbeddingEngine) -> Double {
        guard let model else { return 0.5 }
        var vector = embedding.embed(item)
        return Double(mi_taste_score(model, &vector))
    }

    var updates: Int { model.map { Int(mi_taste_updates($0)) } ?? 0 }

    func export() -> (vector: [Double], bias: Double) {
        guard let model else { return ([], 0) }
        var vector = [Float](repeating: 0, count: Self.dimensions)
        var bias: Float = 0
        mi_taste_export(model, &vector, &bias, Int32(Self.dimensions))
        return (vector.map(Double.init), Double(bias))
    }

    func restore(vector: [Double], bias: Double, updates: Int = 0) {
        guard let model, vector.count == Self.dimensions else { return }
        let floats = vector.map(Float.init)
        _ = mi_taste_import(model, floats, Float(bias), Int32(Self.dimensions))
        mi_taste_set_updates(model, Int32(max(0, updates)))
    }

    func reset() {
        if let model { mi_taste_reset(model) }
    }
}

/// Diagonal-ridge contextual bandit over candidate sources.
///
/// Each source keeps its own weight vector, so the pipeline learns which
/// provenance works for this listener in this context instead of one global
/// average.
final class ContextualBanditEngine {
    static let featureCount = 8

    private var model: OpaquePointer?
    private let arms = MISource.allCases.count

    init() {
        model = mi_bandit_create(Int32(arms), Int32(Self.featureCount), 0.55)
    }

    deinit {
        if let model { mi_bandit_destroy(model) }
    }

    func score(_ source: MISource, features: [Float]) -> Double {
        guard let model, features.count == Self.featureCount else { return 0 }
        return Double(mi_bandit_score(model, Int32(source.armIndex), features))
    }

    /// Bounded, centred bonus for a candidate: the best source it came from.
    /// The bandit nudges the order; it never decides it on its own.
    func bonus(for sources: Set<MISource>, features: [Float]) -> Double {
        guard !sources.isEmpty else { return 0 }
        var best = -Double.greatestFiniteMagnitude
        for source in sources {
            best = max(best, score(source, features: features))
        }
        guard best.isFinite else { return 0 }
        return max(-0.08, min(0.08, (best - 0.5) * 0.16))
    }

    func update(_ source: MISource, features: [Float], reward: Double) {
        guard let model, features.count == Self.featureCount else { return }
        mi_bandit_update(model, Int32(source.armIndex), features, Float(reward))
    }

    func export() -> (weights: [Double], precision: [Double]) {
        guard let model else { return ([], []) }
        let total = arms * Self.featureCount
        var weights = [Float](repeating: 0, count: total)
        var precision = [Float](repeating: 1, count: total)
        mi_bandit_export(model, &weights, &precision)
        return (weights.map(Double.init), precision.map(Double.init))
    }

    func restore(weights: [Double], precision: [Double]) {
        guard let model, weights.count == arms * Self.featureCount else { return }
        let w = weights.map(Float.init)
        if precision.count == weights.count {
            let p = precision.map(Float.init)
            _ = mi_bandit_import(model, w, p)
        } else {
            _ = mi_bandit_import(model, w, nil)
        }
    }

    func reset() {
        if let model { mi_bandit_reset(model) }
    }
}

/// Time-decayed track-to-track sequence model, implemented in C.
final class SequenceModelEngine {
    struct Edge: Sendable {
        var from: String
        var to: String
        var weight: Double
        var at: Double
    }

    private var model: OpaquePointer?
    private var index: [String: Int32] = [:]
    private var names: [String] = []

    init() {
        model = mi_seq_create(8_192, 6 * 3_600)
    }

    deinit {
        if let model { mi_seq_destroy(model) }
    }

    private func slot(_ id: String) -> Int32 {
        if let existing = index[id] { return existing }
        let value = Int32(names.count)
        index[id] = value
        names.append(id)
        return value
    }

    func observe(from: String, to: String, at date: Date, weight: Double = 1) {
        guard let model, from != to, weight > 0 else { return }
        mi_seq_observe(model, slot(from), slot(to), date.timeIntervalSince1970, Float(weight))
    }

    func probability(from: String, to: String, now: Date = Date()) -> Double {
        guard let model, let a = index[from], let b = index[to] else { return 0 }
        return Double(mi_seq_score(model, a, b, now.timeIntervalSince1970))
    }

    func distribution(after id: String, now: Date = Date(), limit: Int = 8) -> [(itemID: String, probability: Double)] {
        guard let model, let a = index[id], limit > 0 else { return [] }
        var ids = [Int32](repeating: 0, count: limit)
        var scores = [Float](repeating: 0, count: limit)
        let count = mi_seq_top(model, a, now.timeIntervalSince1970, Int32(limit), &ids, &scores)
        return (0..<Int(count)).compactMap { position in
            let slot = Int(ids[position])
            guard slot >= 0, slot < names.count else { return nil }
            return (names[slot], Double(scores[position]))
        }
    }

    var edgeCount: Int { model.map { Int(mi_seq_count($0)) } ?? 0 }

    func exportEdges(limit: Int = 20_000) -> [Edge] {
        guard let model, limit > 0 else { return [] }
        var from = [Int32](repeating: 0, count: limit)
        var to = [Int32](repeating: 0, count: limit)
        var weight = [Float](repeating: 0, count: limit)
        var at = [Double](repeating: 0, count: limit)
        let count = mi_seq_export(model, &from, &to, &weight, &at, Int32(limit))
        return (0..<Int(count)).compactMap { position in
            let a = Int(from[position])
            let b = Int(to[position])
            guard a >= 0, a < names.count, b >= 0, b < names.count else { return nil }
            return Edge(from: names[a], to: names[b], weight: Double(weight[position]), at: at[position])
        }
    }

    func restore(_ edges: [Edge]) {
        for edge in edges {
            observe(from: edge.from, to: edge.to, at: Date(timeIntervalSince1970: edge.at), weight: edge.weight)
        }
    }

    func reset() {
        if let model { mi_seq_reset(model) }
        index.removeAll(keepingCapacity: true)
        names.removeAll(keepingCapacity: true)
    }
}

/// Multi-facet taste profile with Wilson confidence.
///
/// A facet seen twice cannot outrank a facet seen two hundred times, because the
/// confidence term is a lower bound, not a raw mean.
final class FacetProfileEngine {
    struct Entry: Sendable {
        var facet: UInt32
        var successes: Double
        var trials: Double
    }

    private var model: OpaquePointer?

    init() {
        model = mi_profile_create(8_192, 90 * 86_400)
    }

    deinit {
        if let model { mi_profile_destroy(model) }
    }

    static func facets(for item: MIMusicItem) -> [(facet: UInt32, weight: Float)] {
        var facets: [(UInt32, Float)] = [(MIKey.hash("artist:\(item.artistKey)"), 1.0)]
        if let genre = item.genreKey { facets.append((MIKey.hash("genre:\(genre)"), 0.8)) }
        if let year = item.releaseYear { facets.append((MIKey.hash("era:\(year / 10 * 10)"), 0.35)) }
        if let energy = item.energy { facets.append((MIKey.hash("energy:\(Int(energy * 4))"), 0.6)) }
        if let tempo = item.tempoBPM, tempo > 0 { facets.append((MIKey.hash("tempo:\(Int(tempo / 30))"), 0.45)) }
        if let valence = item.valence { facets.append((MIKey.hash("valence:\(Int(valence * 4))"), 0.4)) }
        if let album = item.albumID { facets.append((MIKey.hash("album:\(album)"), 0.3)) }
        if let duration = item.durationSeconds {
            facets.append((MIKey.hash("duration:\(Int(min(9, max(0, duration / 45))))"), 0.2))
        }
        return facets
    }

    func observe(_ item: MIMusicItem, reward: Double, weight: Double, at date: Date) {
        guard let model, weight > 0 else { return }
        for entry in Self.facets(for: item) {
            mi_profile_observe(
                model, entry.facet, Float(reward),
                Float(weight * Double(entry.weight)), date.timeIntervalSince1970
            )
        }
    }

    func score(_ item: MIMusicItem, now: Date = Date()) -> (value: Double, confidence: Double) {
        guard let model else { return (0.5, 0) }
        let facets = Self.facets(for: item)
        guard !facets.isEmpty else { return (0.5, 0) }
        var ids = facets.map(\.facet)
        var weights = facets.map(\.weight)
        let value = Double(mi_profile_score(model, &ids, &weights, Int32(ids.count), now.timeIntervalSince1970))
        var confidence = 0.0
        for id in ids {
            confidence += Double(mi_profile_confidence(model, id, now.timeIntervalSince1970))
        }
        return (value, min(1, confidence / Double(ids.count)))
    }

    var count: Int { model.map { Int(mi_profile_count($0)) } ?? 0 }

    func export(limit: Int = 8_192) -> [Entry] {
        guard let model, limit > 0 else { return [] }
        var facets = [UInt32](repeating: 0, count: limit)
        var successes = [Float](repeating: 0, count: limit)
        var trials = [Float](repeating: 0, count: limit)
        let count = mi_profile_export(model, &facets, &successes, &trials, Int32(limit))
        return (0..<Int(count)).map {
            Entry(facet: facets[$0], successes: Double(successes[$0]), trials: Double(trials[$0]))
        }
    }

    func restore(_ entries: [Entry]) {
        guard let model, !entries.isEmpty else { return }
        let facets = entries.map(\.facet)
        let successes = entries.map { Float($0.successes) }
        let trials = entries.map { Float($0.trials) }
        _ = mi_profile_import(model, facets, successes, trials, Int32(entries.count))
    }

    func reset() {
        if let model { mi_profile_reset(model) }
    }
}

/// Binned calibration of predicted scores against observed rewards.
final class ScoreCalibrationEngine {
    static let bins = 12

    private var model: OpaquePointer?

    init() {
        model = mi_cal_create(Int32(Self.bins))
    }

    deinit {
        if let model { mi_cal_destroy(model) }
    }

    func observe(predicted: Double, observed: Double, weight: Double) {
        guard let model, weight > 0 else { return }
        mi_cal_observe(model, Float(predicted), Float(observed), Float(weight))
    }

    func apply(_ predicted: Double) -> Double {
        guard let model else { return predicted }
        return Double(mi_cal_apply(model, Float(predicted)))
    }

    func export() -> [(predicted: Double, observed: Double)] {
        guard let model else { return [] }
        var predicted = [Float](repeating: 0, count: Self.bins)
        var observed = [Float](repeating: 0, count: Self.bins)
        _ = mi_cal_export(model, &predicted, &observed)
        return zip(predicted, observed).map { (Double($0), Double($1)) }
    }

    func restore(_ pairs: [(predicted: Double, observed: Double)]) {
        guard let model, pairs.count == Self.bins else { return }
        let predicted = pairs.map { Float($0.predicted) }
        let observed = pairs.map { Float($0.observed) }
        _ = mi_cal_import(model, predicted, observed)
    }

    func reset() {
        if let model { mi_cal_reset(model) }
    }
}

/// Reciprocal rank fusion over several local ranked lists.
enum RankFusionEngine {
    static func fuse(_ lists: [[String]], k: Int = 60, limit: Int = 40) -> [(id: String, score: Double)] {
        guard !lists.isEmpty, limit > 0 else { return [] }
        var ids: [Int32] = []
        var offsets: [Int32] = [0]
        var lookup: [String: Int32] = [:]
        for list in lists {
            for id in list {
                let value: Int32
                if let existing = lookup[id] {
                    value = existing
                } else {
                    value = Int32(lookup.count)
                    lookup[id] = value
                }
                ids.append(value)
            }
            offsets.append(Int32(ids.count))
        }
        var outIDs = [Int32](repeating: 0, count: limit)
        var scores = [Float](repeating: 0, count: limit)
        var produced: Int32 = 0
        mi_rrf_fuse(ids, offsets, Int32(lists.count), Int32(k), Int32(limit), &outIDs, &scores, &produced)
        let names = lookup.sorted { $0.value < $1.value }.map(\.key)
        return (0..<Int(produced)).compactMap { position in
            let index = Int(outIDs[position])
            guard index >= 0, index < names.count else { return nil }
            return (names[index], Double(scores[position]))
        }
    }
}
