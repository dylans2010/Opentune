import Foundation

/// Genre embedding accumulator: every accepted result adds its genre tokens
/// to a decayed weight vector, producing a normalized taste profile that can
/// score how "in-taste" a new entity's genre is.
///
/// Genres arrive as free text ("Hip-Hop/Rap", "synth pop"); they are reduced
/// to normalized word tokens via `SearchText` so spellings fold together.
struct SearchGenreTasteProfile: Codable, Sendable {
    struct Entry: Codable, Hashable, Sendable {
        var weight: Double
        var lastAt: Date
    }

    static let defaultHalfLife: TimeInterval = 45 * 24 * 3600
    private static let epsilon = 0.02

    var halfLife: TimeInterval
    private(set) var weights: [String: Entry]

    init(halfLife: TimeInterval = SearchGenreTasteProfile.defaultHalfLife, weights: [String: Entry] = [:]) {
        self.halfLife = max(halfLife, 3600)
        self.weights = weights
    }

    private enum CodingKeys: String, CodingKey {
        case halfLife
        case weights
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            halfLife: try container.decodeIfPresent(TimeInterval.self, forKey: .halfLife) ?? Self.defaultHalfLife,
            weights: try container.decodeIfPresent([String: Entry].self, forKey: .weights) ?? [:]
        )
    }

    var isEmpty: Bool { weights.isEmpty }

    private func decayFactor(age: TimeInterval) -> Double {
        exp(-log(2) * max(0, age) / halfLife)
    }

    private func decayed(_ entry: Entry, at now: Date) -> Double {
        entry.weight * decayFactor(age: now.timeIntervalSince(entry.lastAt))
    }

    static func genreTokens(_ rawGenre: String?) -> [String] {
        guard let rawGenre else { return [] }
        return SearchText.tokens(rawGenre).filter { $0.count > 1 }
    }

    /// Credits the genre tokens of an accepted entity.
    mutating func accept(entity: SearchEntity, weight: Double = 1, at now: Date = Date()) {
        for token in Self.genreTokens(entity.genre) {
            credit(token, weight: weight, at: now)
        }
    }

    /// Credits a raw genre string (e.g. from a browse card without an entity).
    mutating func accept(genre rawGenre: String, weight: Double = 1, at now: Date = Date()) {
        for token in Self.genreTokens(rawGenre) {
            credit(token, weight: weight, at: now)
        }
    }

    private mutating func credit(_ token: String, weight: Double, at now: Date) {
        var entry = weights[token] ?? Entry(weight: 0, lastAt: now)
        entry.weight = min(8, decayed(entry, at: now) + max(0, weight))
        entry.lastAt = now
        weights[token] = entry
    }

    /// L1-normalized taste vector — sums to 1 across tokens.
    func vector(at now: Date = Date()) -> [String: Double] {
        var vector: [String: Double] = [:]
        var total = 0.0
        for (token, entry) in weights {
            let weight = decayed(entry, at: now)
            guard weight > Self.epsilon else { continue }
            vector[token] = weight
            total += weight
        }
        guard total > 0 else { return [:] }
        return vector.mapValues { $0 / total }
    }

    /// Sum of the normalized profile mass covered by the given genre's tokens.
    func affinity(forGenre rawGenre: String?, at now: Date = Date()) -> Double {
        let profile = vector(at: now)
        guard !profile.isEmpty else { return 0 }
        return Self.genreTokens(rawGenre).reduce(0) { $0 + (profile[$1] ?? 0) }
    }

    func affinity(for entity: SearchEntity, at now: Date = Date()) -> Double {
        affinity(forGenre: entity.genre, at: now)
    }

    func topGenres(limit: Int, at now: Date = Date()) -> [(token: String, weight: Double)] {
        vector(at: now)
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .map { (token: $0.key, weight: $0.value) }
    }

    mutating func prune(at now: Date = Date()) {
        weights = weights.filter { decayed($0.value, at: now) > Self.epsilon }
    }
}
