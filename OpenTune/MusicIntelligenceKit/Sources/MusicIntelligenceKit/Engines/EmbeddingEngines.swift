import Foundation
import MusicIntelligenceCXX

/// Deterministic feature-hash embeddings from metadata that Listenify really has.
///
/// This is not a learned neural representation: it is a stable, versioned bag of
/// musical facets (artist, title, genre, era, duration, real audio features).
/// A nil audio field never becomes a guessed value.
final class MusicEmbeddingEngine {
    static let dimensions = 96
    static let version = MusicIntelligenceVersion.embedding

    private var cache: [String: [Float]] = [:]

    func embed(_ item: MIMusicItem) -> [Float] {
        if let cached = cache[item.id] { return cached }
        let vector = compute(item)
        if cache.count > 8_000 { cache.removeAll(keepingCapacity: true) }
        cache[item.id] = vector
        return vector
    }

    private func compute(_ item: MIMusicItem) -> [Float] {
        var hashes: [UInt32] = []
        var weights: [Float] = []

        func add(_ token: String, _ weight: Float) {
            hashes.append(MIKey.hash(token))
            weights.append(weight)
        }

        add("artist:\(item.artistKey)", 1.6)
        for token in MIKey.tokens(item.title) where token.count > 1 { add("title:\(token)", 0.5) }
        if let genre = item.genreKey {
            add("genre:\(genre)", 1.4)
            for token in genre.split(separator: " ") { add("genre-token:\(token)", 0.4) }
        }
        if let year = item.releaseYear { add("era:\(year / 10)", 0.7) }
        if let duration = item.durationSeconds {
            let bucket = Int(min(9, max(0, duration / 45)))  // 45 s buckets, capped
            add("duration:\(bucket)", 0.3)
        }
        if let albumID = item.albumID { add("album:\(albumID)", 0.4) }
        // Real audio facets only.
        if let energy = item.energy { add("energy:\(Int(energy * 4))", 1.1) }
        if let tempo = item.tempoBPM, tempo > 0 { add("tempo:\(Int(tempo / 30))", 0.8) }
        if let acoustic = item.acousticness { add("acoustic:\(acoustic > 0.5 ? 1 : 0)", 0.5) }
        if let instrumental = item.instrumentalness { add("instrumental:\(instrumental > 0.5 ? 1 : 0)", 0.5) }
        if let valence = item.valence { add("valence:\(Int(valence * 4))", 0.6) }
        if item.isExplicit == true { add("explicit", 0.2) }

        var output = [Float](repeating: 0, count: Self.dimensions)
        mi_hash_embed(hashes, weights, Int32(hashes.count), Int32(Self.dimensions), &output)
        return output
    }

    /// Cosine similarity of metadata embeddings in [-1, 1].
    func similarity(_ a: MIMusicItem, _ b: MIMusicItem) -> Double {
        let va = embed(a), vb = embed(b)
        return Double(mi_kern_cosine(va, vb, Int32(Self.dimensions)))
    }
}

/// Audio similarity from real analysed features only. Returns nil when the
/// feature set is too thin to make an honest comparison.
final class AudioSimilarityEngine {
    struct Features: Sendable {
        var tempoBPM: Double
        var energy: Double
        var loudnessDB: Double?
        var acousticness: Double?
        var instrumentalness: Double?
        var valence: Double?
        var key: String?
    }

    func features(of item: MIMusicItem) -> Features? {
        guard let tempo = item.tempoBPM, tempo > 0, let energy = item.energy else { return nil }
        return Features(
            tempoBPM: tempo, energy: energy, loudnessDB: item.loudnessDB,
            acousticness: item.acousticness, instrumentalness: item.instrumentalness,
            valence: item.valence, key: item.musicalKey
        )
    }

    /// Tempo-aware similarity: half/double time is the same groove.
    func tempoCloseness(_ a: Double, _ b: Double) -> Double {
        guard a > 0, b > 0 else { return 0 }
        let direct = abs(a - b) / a
        let half = abs(a * 2 - b) / (a * 2)
        let double = abs(a - b * 2) / a
        let ratio = min(direct, min(half, double))
        return max(0, 1 - ratio * 1.8)
    }

    func similarity(_ a: MIMusicItem, _ b: MIMusicItem) -> Double? {
        guard let fa = features(of: a), let fb = features(of: b) else { return nil }
        var total = 0.0
        var weight = 0.0
        total += tempoCloseness(fa.tempoBPM, fb.tempoBPM) * 2.0
        weight += 2.0
        total += (1 - min(1, abs(fa.energy - fb.energy))) * 2.5
        weight += 2.5
        if let la = fa.loudnessDB, let lb = fb.loudnessDB {
            total += (1 - min(1, abs(la - lb) / 18)) * 0.8
            weight += 0.8
        }
        if let aa = fa.acousticness, let ab = fb.acousticness {
            total += (1 - min(1, abs(aa - ab))) * 1.2
            weight += 1.2
        }
        if let ia = fa.instrumentalness, let ib = fb.instrumentalness {
            total += (1 - min(1, abs(ia - ib))) * 0.7
            weight += 0.7
        }
        if let va = fa.valence, let vb = fb.valence {
            total += (1 - min(1, abs(va - vb))) * 0.8
            weight += 0.8
        }
        if let ka = fa.key, let kb = fb.key {
            total += (ka == kb ? 1 : 0.25) * 0.5
            weight += 0.5
        }
        guard weight > 0 else { return nil }
        return total / weight
    }
}

/// ANN index over the catalogue embeddings currently registered.
final class VectorSearchEngine {
    private var index: OpaquePointer?
    private var ids: [Int32] = []
    private var external: [String] = []
    private var dirty = true
    private let engine: MusicEmbeddingEngine
    private let dimensions = Int32(MusicEmbeddingEngine.dimensions)

    init(embedding: MusicEmbeddingEngine) {
        self.engine = embedding
        index = mi_ann_create(dimensions, 10, 48)
        if let index { mi_ann_reserve(index, 4_096) }
    }

    deinit {
        if let index { mi_ann_destroy(index) }
    }

    func markDirty() { dirty = true }

    func rebuild(items: [MIMusicItem]) {
        if let old = index { mi_ann_destroy(old) }
        index = mi_ann_create(dimensions, 10, 48)
        ids.removeAll(keepingCapacity: true)
        external.removeAll(keepingCapacity: true)
        guard let index else { return }
        mi_ann_reserve(index, Int32(max(items.count, 64)))
        for (offset, item) in items.enumerated() {
            var vector = engine.embed(item)
            let slot = mi_ann_add(index, &vector, Int32(offset))
            if slot >= 0 {
                ids.append(slot)
                external.append(item.id)
            }
        }
        dirty = false
    }

    func search(_ query: MIMusicItem, limit: Int, allowed: Set<String>? = nil) -> [(id: String, score: Double)] {
        guard let index, !dirty else { return [] }
        var vector = engine.embed(query)
        var filterIDs: [Int32] = []
        if let allowed {
            for (offset, id) in external.enumerated() where allowed.contains(id) {
                filterIDs.append(Int32(offset))
            }
            if filterIDs.isEmpty { return [] }
            mi_ann_set_filter(index, filterIDs, Int32(filterIDs.count))
        } else {
            mi_ann_set_filter(index, nil, -1)
        }
        defer {
            if allowed != nil { mi_ann_set_filter(index, nil, -1) }
        }
        var outIDs = [Int32](repeating: 0, count: max(1, limit))
        var scores = [Float](repeating: 0, count: max(1, limit))
        var count: Int32 = 0
        mi_ann_search(index, &vector, Int32(limit), &outIDs, &scores, &count)
        return (0..<Int(count)).compactMap { position in
            let offset = Int(outIDs[position])
            guard offset >= 0, offset < external.count else { return nil }
            return (external[offset], Double(scores[position]))
        }
    }

    var count: Int { external.count }
}
