import Foundation
import MusicIntelligenceCXX

/// Weighted music relationship graph.
///
/// Edges come from two honest sources only: catalogue metadata
/// (`artist→genre`, `album→artist`, `song→album`) and real co-listening inside a
/// session. No cross-user data is involved.
final class MusicRelationshipGraphEngine {
    private var edges: [String: [String: Double]] = [:]
    private var nodeIndex: [String: Int32] = [:]
    private var nodeNames: [String] = []
    private(set) var isDirty = true

    static func song(_ id: String) -> String { "song:\(id)" }
    static func artist(_ key: String) -> String { "artist:\(key)" }
    static func genre(_ key: String) -> String { "genre:\(key)" }
    static func album(_ id: String) -> String { "album:\(id)" }

    func addEdge(_ source: String, _ target: String, weight: Double) {
        guard !source.isEmpty, !target.isEmpty, source != target, weight > 0 else { return }
        var row = edges[source] ?? [:]
        row[target] = min(10, (row[target] ?? 0) + weight)
        edges[source] = row
        isDirty = true
    }

    func register(_ item: MIMusicItem) {
        let song = Self.song(item.id)
        addEdge(song, Self.artist(item.artistKey), weight: 1)
        if let albumID = item.albumID { addEdge(song, Self.album(albumID), weight: 0.9) }
        if let genre = item.genreKey { addEdge(Self.artist(item.artistKey), Self.genre(genre), weight: 0.8) }
        if let year = item.releaseYear {
            addEdge(song, "era:\(year / 10 * 10)", weight: 0.3)
        }
    }

    /// Co-listening inside one session is the strongest relationship signal.
    func noteCoListening(_ first: String, _ second: String) {
        guard first != second else { return }
        addEdge(Self.song(first), Self.song(second), weight: 0.4)
        addEdge(Self.song(second), Self.song(first), weight: 0.4)
    }

    func load(_ stored: [LocalStorageEngine.Edge]) {
        for edge in stored {
            edges[edge.source, default: [:]][edge.target] = edge.weight
        }
        isDirty = true
    }

    func export(limit: Int = 20_000) -> [LocalStorageEngine.Edge] {
        var output: [LocalStorageEngine.Edge] = []
        output.reserveCapacity(min(limit, 2_000))
        outer: for (source, row) in edges {
            for (target, weight) in row {
                output.append(.init(source: source, target: target, kind: "rel", weight: weight))
                if output.count >= limit { break outer }
            }
        }
        return output
    }

    func neighbours(of node: String, limit: Int) -> [(node: String, weight: Double)] {
        (edges[node] ?? [:]).sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) }
    }

    private func rebuildIndex() {
        nodeIndex.removeAll(keepingCapacity: true)
        nodeNames.removeAll(keepingCapacity: true)
        func node(_ name: String) -> Int32 {
            if let index = nodeIndex[name] { return index }
            let index = Int32(nodeNames.count)
            nodeIndex[name] = index
            nodeNames.append(name)
            return index
        }
        for source in edges.keys { _ = node(source) }
        for row in edges.values { for target in row.keys { _ = node(target) } }
        isDirty = false
    }

    /// Personalised random walk with restart from the given nodes.
    func rank(seeds: [String], damping: Double = 0.35, iterations: Int = 12) -> [(node: String, score: Double)] {
        if isDirty { rebuildIndex() }
        guard !nodeNames.isEmpty else { return [] }
        var sourceNodes: [Int32] = []
        var targetNodes: [Int32] = []
        var weights: [Float] = []
        for (source, row) in edges {
            guard let s = nodeIndex[source] else { continue }
            for (target, weight) in row {
                guard let t = nodeIndex[target] else { continue }
                sourceNodes.append(s)
                targetNodes.append(t)
                weights.append(Float(weight))
            }
        }
        var output = [Float](repeating: 0, count: nodeNames.count)
        mi_graph_rank(sourceNodes, targetNodes, weights, Int32(sourceNodes.count), Int32(nodeNames.count), Float(damping), Int32(iterations), &output)

        var score = output
        let validSeeds = seeds.compactMap { nodeIndex[$0] }
        if !validSeeds.isEmpty {
            // Restart distribution biased to the seeds.
            var bias = [Float](repeating: 0, count: nodeNames.count)
            for seed in validSeeds { bias[Int(seed)] += 1 }
            for index in bias.indices { bias[index] /= Float(validSeeds.count) }
            for index in score.indices { score[index] = score[index] * (1 - Float(damping)) + bias[index] * Float(damping) }
        }
        return score.enumerated()
            .sorted { $0.element > $1.element }
            .prefix(120)
            .map { (nodeNames[$0.offset], Double($0.element)) }
    }

    var nodeCount: Int { nodeNames.count }
    var edgeCount: Int { edges.values.reduce(0) { $0 + $1.count } }

    func wipe() {
        edges.removeAll()
        nodeIndex.removeAll()
        nodeNames.removeAll()
        isDirty = true
    }
}

/// Relations derived from the graph, restricted to one node kind.
final class ArtistRelationshipEngine {
    private let graph: MusicRelationshipGraphEngine

    init(graph: MusicRelationshipGraphEngine) { self.graph = graph }

    /// Artists reached from an artist through the graph (shared genre cohorts).
    func related(to artistKey: String, limit: Int) -> [(artist: String, weight: Double)] {
        let node = MusicRelationshipGraphEngine.artist(artistKey)
        var scores: [String: Double] = [:]
        for (genreNode, weight) in graph.neighbours(of: node, limit: 6).filter({ $0.node.hasPrefix("genre:") }) {
            for (peer, peerWeight) in graph.neighbours(of: genreNode, limit: 40) where peer.hasPrefix("artist:") {
                guard peer != node else { continue }
                scores[String(peer.dropFirst("artist:".count)), default: 0] += weight * peerWeight
            }
        }
        return scores.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) }
    }
}

final class GenreRelationshipEngine {
    private let graph: MusicRelationshipGraphEngine

    init(graph: MusicRelationshipGraphEngine) { self.graph = graph }

    func cohorts(of genreKey: String, limit: Int) -> [(genre: String, weight: Double)] {
        var scores: [String: Double] = [:]
        let artists = graph.neighbours(of: MusicRelationshipGraphEngine.genre(genreKey), limit: 30)
        for (artistNode, weight) in artists where artistNode.hasPrefix("artist:") {
            for (peer, peerWeight) in graph.neighbours(of: artistNode, limit: 10) where peer.hasPrefix("genre:") {
                guard peer != MusicRelationshipGraphEngine.genre(genreKey) else { continue }
                scores[String(peer.dropFirst("genre:".count)), default: 0] += weight * peerWeight
            }
        }
        return scores.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) }
    }
}

/// The listener's own interest graph: dimension nodes with learned weights and
/// dated co-occurrence, used for neighbourhood evidence (not a taste average).
final class UserInterestGraphEngine {
    private var weights: [String: Double] = [:]
    private var updated: [String: Date] = [:]
    private let halfLife: TimeInterval = 45 * 86_400

    func reinforce(_ node: String, by amount: Double, at date: Date) {
        let age = date.timeIntervalSince(updated[node] ?? date)
        let decayed = (weights[node] ?? 0) * Double(mi_kern_decay(age, halfLife))
        weights[node] = min(20, decayed + amount)
        updated[node] = date
    }

    func weight(_ node: String, now: Date = Date()) -> Double {
        guard let value = weights[node], let date = updated[node] else { return 0 }
        return value * Double(mi_kern_decay(now.timeIntervalSince(date), halfLife))
    }

    func score(for item: MIMusicItem, now: Date = Date()) -> Double {
        let artist = weight("artist:\(item.artistKey)", now: now)
        let genre = item.genreKey.map { weight("genre:\($0)", now: now) } ?? 0
        let era = item.releaseYear.map { weight("era:\($0 / 10 * 10)", now: now) } ?? 0
        return min(1, (artist * 0.5 + genre * 0.3 + era * 0.2) / 6)
    }

    func topNodes(limit: Int, now: Date = Date()) -> [(node: String, weight: Double)] {
        weights.keys.map { ($0, weight($0, now: now)) }.filter { $0.1 > 0.05 }
            .sorted { $0.1 > $1.1 }.prefix(limit).map { ($0.0, $0.1) }
    }

    func wipe() {
        weights.removeAll()
        updated.removeAll()
    }
}
