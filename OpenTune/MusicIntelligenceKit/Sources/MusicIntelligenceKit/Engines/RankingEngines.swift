import Foundation
import MusicIntelligenceCXX

public enum MISource: String, Sendable, CaseIterable {
    case library, session, similar, artistGraph, genreGraph, recent, forgotten
    case search, playlist, catalogue, exploration, history, transition

    /// Stable arm index for the contextual bandit.
    var armIndex: Int { MISource.allCases.firstIndex(of: self) ?? 0 }
}

struct MICandidate: Sendable {
    var item: MIMusicItem
    var sources: Set<MISource>
    var seedSimilarity: Double
    var graphScore: Double
    var order: Int
}

/// Multi-source candidate generation. Every candidate carries its provenance so
/// ranking can explain itself and the bandit can credit the right source.
final class CandidateGenerationEngine {
    func generate(
        pool: [MIMusicItem],
        request: MIRequest,
        seeds: [MIMusicItem],
        libraryIDs: Set<String>,
        recentIDs: Set<String>,
        forgottenIDs: Set<String>,
        playlistIDs: Set<String>,
        graph: MusicRelationshipGraphEngine,
        embedding: MusicEmbeddingEngine,
        limit: Int = 400
    ) -> [MICandidate] {
        guard !pool.isEmpty else { return [] }
        var candidates: [MICandidate] = []
        candidates.reserveCapacity(min(pool.count, limit))

        let seedVectors = seeds.map { embedding.embed($0) }
        // One graph walk per request, reused for every candidate.
        let seedNodes = seeds.map { MusicRelationshipGraphEngine.song($0.id) }
        var graphScores: [String: Double] = [:]
        if !seedNodes.isEmpty {
            for entry in graph.rank(seeds: seedNodes, damping: 0.3, iterations: 8) {
                graphScores[entry.node] = entry.score
            }
        }

        for (offset, item) in pool.enumerated() {
            if item.isLocal && !request.allowLocalFiles { continue }
            if request.exclude.contains(item.id) { continue }
            if request.libraryOnly && !libraryIDs.contains(item.id) { continue }
            var sources: Set<MISource> = []
            if libraryIDs.contains(item.id) { sources.insert(.library) }
            if recentIDs.contains(item.id) { sources.insert(.recent) }
            if forgottenIDs.contains(item.id) { sources.insert(.forgotten) }
            if playlistIDs.contains(item.id) { sources.insert(.playlist) }

            var similarity = 0.0
            if !seedVectors.isEmpty {
                let vector = embedding.embed(item)
                for seed in seedVectors {
                    similarity = max(similarity, Double(mi_kern_cosine(seed, vector, Int32(MusicEmbeddingEngine.dimensions))))
                }
                if similarity > 0.25 {
                    sources.insert(.similar)
                    if seeds.contains(where: { $0.artistKey == item.artistKey }) { sources.insert(.session) }
                }
            }
            if seeds.contains(where: { $0.artistKey == item.artistKey }) { sources.insert(.session) }
            if seeds.contains(where: { $0.genreKey != nil && $0.genreKey == item.genreKey }) { sources.insert(.artistGraph) }

            let graphScore = graphScores[MusicRelationshipGraphEngine.song(item.id)] ?? 0
            if graphScore > 0.002 { sources.insert(.genreGraph) }

            if sources.isEmpty {
                if request.libraryOnly { continue }
                sources.insert(.catalogue)
            }
            candidates.append(MICandidate(
                item: item, sources: sources, seedSimilarity: max(0, similarity),
                graphScore: min(1, graphScore * 12), order: offset
            ))
            if candidates.count >= limit { break }
        }
        return candidates
    }
}

/// Multi-objective scoring with locally learned coefficients.
final class RankingIntelligenceEngine {
    struct Input {
        var candidate: MICandidate
        var longTerm: Double
        var shortTerm: Double
        var contextMultiplier: Double
        var temporal: Double
        var anchor: Double
        var habit: Double
        var novelty: Double
        var familiarity: Double
        var momentum: Double
        var transition: Double
        var negativePenalty: Double
        var exploration: Double
        var confidence: Double
        /// Learned latent taste score in [0, 1].
        var taste: Double
        /// Wilson-scored facet profile value in [0, 1].
        var profile: Double
        var profileConfidence: Double
        /// Optimistic contextual-bandit bonus.
        var bandit: Double
        /// Strength of the session anchor, shared by every candidate.
        var anchorStrength: Double
        /// Title of the seed, for a specific "because you played…" reason.
        var seedTitle: String?
    }

    struct Output {
        var score: Double
        var components: [String: Double]
        var reasons: [String]
        var features: [Float]
    }

    func score(_ input: Input, online: OnlineLearningEngine) -> Output {
        let pref = min(1, max(0, input.longTerm))
        let short = min(1, max(0, input.shortTerm))
        let components: [String: Double] = [
            "preference": pref,
            "anchorWeight": min(1, input.anchor / 0.55),
            "recent": short,
            "similarity": input.candidate.seedSimilarity,
            "graph": input.candidate.graphScore,
            "context": input.contextMultiplier,
            "temporal": input.temporal,
            "anchor": input.anchor,
            "habit": input.habit,
            "novelty": input.novelty,
            "familiarity": input.familiarity,
            "momentum": input.momentum,
            "transition": input.transition,
            "penalty": input.negativePenalty,
            "exploration": input.exploration,
            "confidence": input.confidence,
            "taste": input.taste,
            "profile": input.profile,
            "profileConfidence": input.profileConfidence,
            "bandit": input.bandit,
        ]
        // A strong session anchor makes long-term history secondary, so a song
        // chosen from Search does not flip the session to unrelated favourites.
        let anchorWeight = min(1, input.anchor / 0.55)
        let anchorAdjustedPreference = pref * (1 - 0.45 * anchorWeight)
        let features: [Float] = [
            1,
            Float(anchorAdjustedPreference),
            Float(short),
            Float(min(1, max(0, input.contextMultiplier - 0.85) / 0.3)),
            Float(input.candidate.seedSimilarity),
            Float(min(1, pref * 0.5 + input.anchor)),
            Float(min(1, (input.candidate.item.genreKey.map { _ in 1.0 } ?? 0) * 0.5 + input.habit)),
            Float(input.novelty),
            Float(input.familiarity),
            Float(input.momentum),
            Float(input.exploration),
            Float(input.confidence),
            Float(input.taste),
            Float(input.profile),
            Float(max(0, input.bandit)),
            Float(input.transition),
        ]
        var probability = online.predict(features)
        probability += input.anchor * 0.22
        probability += input.candidate.graphScore * 0.08
        probability += input.transition * 0.06
        probability += input.temporal * 0.02
        // The latent taste model and the facet profile are the two strongest
        // per-listener signals; the bandit adds a bounded exploration bonus.
        // A strong session anchor suppresses all three, so an explicit choice
        // (Search, Siri, a manual pick) is never overruled by history.
        let personalizationScale = 1 - 0.8 * min(1, input.anchorStrength / 0.55)
        probability += (input.taste - 0.5) * 0.38 * personalizationScale
        probability += (input.profile - 0.5) * 0.26 * input.profileConfidence * personalizationScale
        probability += input.bandit * personalizationScale
        probability -= input.negativePenalty
        // No upper clamp: a very strong signal must still sort above a slightly
        // weaker one. Callers clamp the reported score, not the ordering.
        probability = max(0, probability)

        var reasons: [String] = []
        if input.anchor > 0.2 { reasons.append("Fits what you started this session with") }
        if input.shortTerm > 0.65 { reasons.append("You have been playing music like this recently") }
        if input.longTerm > 0.65, input.shortTerm <= 0.65 { reasons.append("Close to a long-term favourite") }
        if input.candidate.seedSimilarity > 0.45 {
            if let title = input.seedTitle, !title.isEmpty {
                reasons.append("Sounds like \(title)")
            } else {
                reasons.append("Sounds like the song you chose")
            }
        }
        if input.candidate.sources.contains(.forgotten) { reasons.append("You have not played it in a while") }
        if input.candidate.sources.contains(.recent) { reasons.append("From your recent listening") }
        if input.habit > 0.1 { reasons.append("Fits your usual listening at this time") }
        if input.taste > 0.62 { reasons.append("Matches the taste model built from your listening") }
        if input.profile > 0.6, input.profileConfidence > 0.3 {
            reasons.append("Close to artists and genres you keep choosing")
        }
        if reasons.isEmpty {
            if input.novelty > 0.6 { reasons.append("Something outside your usual rotation") }
            else { reasons.append("Related to your library") }
        }
        return Output(score: probability, components: components, reasons: Array(reasons.prefix(3)), features: features)
    }
}

/// MMR over candidate embeddings.
final class RecommendationDiversityEngine {
    func select(_ scored: [(candidate: MICandidate, score: Double)], lambda: Double, limit: Int, embedding: MusicEmbeddingEngine) -> [Int] {
        guard !scored.isEmpty else { return [] }
        let count = scored.count
        let dim = MusicEmbeddingEngine.dimensions
        var scores = [Float](repeating: 0, count: count)
        var vectors = [Float](repeating: 0, count: count * dim)
        for (offset, entry) in scored.enumerated() {
            scores[offset] = Float(entry.score)
            let vector = embedding.embed(entry.candidate.item)
            vectors.replaceSubrange(offset * dim..<(offset + 1) * dim, with: vector)
        }
        var indices = [Int32](repeating: 0, count: min(limit, count))
        var produced: Int32 = 0
        mi_mmr_select(scores, vectors, Int32(count), Int32(dim), Float(lambda), Int32(min(limit, count)), &indices, &produced)
        return (0..<Int(produced)).map { Int(indices[$0]) }
    }
}

/// Thompson sampling over candidate sources, so the pipeline learns which
/// provenance actually satisfies this listener.
final class ExplorationExploitationEngine {
    private var alphas: [MISource: Double] = [:]
    private var betas: [MISource: Double] = [:]
    private var rng: UInt64 = 0x9E3779B97F4A7C15

    init() {
        for source in MISource.allCases { alphas[source] = 1; betas[source] = 1 }
    }

    func sampleBonus(for source: MISource) -> Double {
        let sample = mi_kern_beta_sample(Float(alphas[source] ?? 1), Float(betas[source] ?? 1), &rng)
        // Centred bonus: an under-tested source gets a small chance to win.
        return (sample - 0.5) * 0.12
    }

    func reward(_ sources: Set<MISource>, success: Bool) {
        for source in sources {
            if success { alphas[source, default: 1] += 1 } else { betas[source, default: 1] += 1 }
        }
    }

    func snapshot() -> [String: (alpha: Double, beta: Double)] {
        Dictionary(uniqueKeysWithValues: MISource.allCases.map { ($0.rawValue, (alphas[$0] ?? 1, betas[$0] ?? 1)) })
    }

    func restore(_ stored: [String: (alpha: Double, beta: Double)]) {
        for (key, value) in stored {
            guard let source = MISource(rawValue: key) else { continue }
            alphas[source] = max(0.5, value.alpha)
            betas[source] = max(0.5, value.beta)
        }
    }
}

/// Explicit and implicit rejection with time decay.
final class NegativeFeedbackEngine {
    private var dismissed: [String: Date] = [:]
    private var skipped: [String: (count: Int, at: Date)] = [:]
    private var dislikedArtists: [String: Date] = [:]

    func record(_ event: MIEvent) {
        guard let itemID = event.itemID else { return }
        switch event.kind {
        case .recommendationDismissed, .unliked:
            dismissed[itemID] = event.at
        case .playbackSkippedEarly:
            let entry = skipped[itemID] ?? (0, event.at)
            skipped[itemID] = (min(6, entry.count + 1), event.at)
        case .playbackCompleted, .liked, .libraryAdded:
            dismissed.removeValue(forKey: itemID)
            skipped.removeValue(forKey: itemID)
        default:
            break
        }
        if dismissed.count > 4_000 { dismissed.removeValue(forKey: dismissed.keys.first ?? "") }
    }

    func penalty(for item: MIMusicItem, now: Date = Date()) -> Double {
        var value = 0.0
        if let date = dismissed[item.id] {
            value += 0.35 * exp(-now.timeIntervalSince(date) / (21 * 86_400))
        }
        if let entry = skipped[item.id] {
            value += min(0.3, Double(entry.count) * 0.08 * exp(-now.timeIntervalSince(entry.at) / (10 * 86_400)))
        }
        if let date = dislikedArtists[item.artistKey], now.timeIntervalSince(date) < 30 * 86_400 {
            value += 0.25
        }
        return min(0.6, value)
    }

    func isBlocked(_ item: MIMusicItem, now: Date = Date()) -> Bool {
        if let date = dislikedArtists[item.artistKey], now.timeIntervalSince(date) < 3 * 86_400 { return true }
        if let date = dismissed[item.id], now.timeIntervalSince(date) < 86_400 { return true }
        return false
    }

    func block(artistKey: String, at date: Date = Date()) {
        dislikedArtists[artistKey] = date
    }

    func unblock(artistKey: String) {
        dislikedArtists.removeValue(forKey: artistKey)
    }

    func wipe() {
        dismissed.removeAll()
        skipped.removeAll()
        dislikedArtists.removeAll()
    }
}

/// Chooses a safe strategy when there is little or no evidence.
final class ColdStartIntelligenceEngine {
    enum Strategy: String, Sendable {
        case empty          // no catalogue
        case libraryOnly    // no behaviour yet; show the library, do not guess
        case artistCohort   // one seed artist only
        case balanced       // some evidence
        case personalised  // strong evidence
    }

    func strategy(evidence: Int, catalogueCount: Int, seedArtist: Bool) -> Strategy {
        if catalogueCount == 0 { return .empty }
        if evidence == 0 { return seedArtist ? .artistCohort : .libraryOnly }
        if evidence < 12 { return .artistCohort }
        if evidence < 60 { return .balanced }
        return .personalised
    }
}

/// Predicts the next track from the transition model and memory.
final class PredictiveListeningEngine {
    struct Prediction: Sendable {
        var itemID: String
        var probability: Double
    }

    func predict(
        after itemID: String?,
        patterns: ListeningPatternEngine,
        memory: MusicMemoryEngine,
        limit: Int
    ) -> [Prediction] {
        guard let itemID else { return [] }
        let transitions = patterns.predict(after: itemID, limit: limit * 2)
        return transitions.prefix(limit).map { entry in
            let familiarity = memory.familiarity(entry.itemID)
            return Prediction(itemID: entry.itemID, probability: entry.probability * (0.7 + 0.3 * familiarity))
        }
    }
}
