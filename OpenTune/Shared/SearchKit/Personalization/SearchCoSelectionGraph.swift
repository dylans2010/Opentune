import Foundation

/// Co-selection graph: entities the user picks in the same session reinforce
/// each other. Opening "Song A" then "Artist B" in one sitting means showing B
/// later should lend A a small boost — and vice versa.
///
/// Edges are bidirectional, weighted, and decay exponentially with a
/// half-life; pruning drops edges that faded below a floor.
struct SearchCoSelectionGraph: Codable, Sendable {
    struct Edge: Codable, Hashable, Sendable {
        var weight: Double
        var lastAt: Date
    }

    static let defaultHalfLife: TimeInterval = 30 * 24 * 3600
    static let maximumGroupSize = 12
    static let maximumNeighborsPerNode = 40
    private static let epsilon = 0.05

    var halfLife: TimeInterval
    private(set) var adjacency: [String: [String: Edge]]

    init(halfLife: TimeInterval = SearchCoSelectionGraph.defaultHalfLife, adjacency: [String: [String: Edge]] = [:]) {
        self.halfLife = max(halfLife, 3600)
        self.adjacency = adjacency
    }

    private enum CodingKeys: String, CodingKey {
        case halfLife
        case adjacency
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            halfLife: try container.decodeIfPresent(TimeInterval.self, forKey: .halfLife) ?? Self.defaultHalfLife,
            adjacency: try container.decodeIfPresent([String: [String: Edge]].self, forKey: .adjacency) ?? [:]
        )
    }

    var nodeCount: Int { adjacency.count }

    private func decayFactor(age: TimeInterval) -> Double {
        exp(-log(2) * max(0, age) / halfLife)
    }

    private func decayed(_ edge: Edge, at now: Date) -> Double {
        edge.weight * decayFactor(age: now.timeIntervalSince(edge.lastAt))
    }

    /// Links every unordered pair of a same-session selection group. Groups
    /// are deduplicated and capped so a huge play-through can't explode the
    /// pair count quadratically.
    mutating func noteCoSelection(_ entityIDs: [String], at now: Date = Date()) {
        var seen = Set<String>()
        let ids = entityIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
            .prefix(Self.maximumGroupSize)
        let list = Array(ids)
        guard list.count >= 2 else { return }
        for i in 0..<list.count {
            for j in (i + 1)..<list.count {
                strengthen(from: list[i], to: list[j], at: now)
                strengthen(from: list[j], to: list[i], at: now)
            }
        }
    }

    private mutating func strengthen(from source: String, to target: String, at now: Date) {
        var neighbors = adjacency[source] ?? [:]
        var edge = neighbors[target] ?? Edge(weight: 0, lastAt: now)
        edge.weight = min(8, decayed(edge, at: now) + 1)
        edge.lastAt = now
        neighbors[target] = edge
        adjacency[source] = neighbors
    }

    /// Strongest still-active neighbours of an entity, decayed weight applied.
    func related(to entityID: String, limit: Int = 10, at now: Date = Date()) -> [(entityID: String, weight: Double)] {
        guard let neighbors = adjacency[entityID] else { return [] }
        var ranked: [(entityID: String, weight: Double)] = []
        ranked.reserveCapacity(neighbors.count)
        for (neighbor, edge) in neighbors {
            let weight = decayed(edge, at: now)
            if weight > Self.epsilon {
                ranked.append((entityID: neighbor, weight: weight))
            }
        }
        ranked.sort { lhs, rhs in
            lhs.weight == rhs.weight ? lhs.entityID < rhs.entityID : lhs.weight > rhs.weight
        }
        if ranked.count > limit {
            ranked.removeSubrange(limit...)
        }
        return ranked
    }

    /// Reinforcement in `[0, 1]` for a candidate given entities already
    /// selected this session — saturating sum of decayed edge weights.
    func reinforcement(for entityID: String, given anchors: Set<String>, at now: Date = Date()) -> Double {
        guard let neighbors = adjacency[entityID], !anchors.isEmpty else { return 0 }
        var total = 0.0
        for anchor in anchors {
            guard let edge = neighbors[anchor] else { continue }
            total += decayed(edge, at: now)
        }
        return min(1, log1p(total) / log1p(4))
    }

    /// Removes dead edges and caps each node's neighbour list at the
    /// strongest `maximumNeighborsPerNode`.
    mutating func prune(at now: Date = Date()) {
        for node in Array(adjacency.keys) {
            guard let neighbors = adjacency[node] else { continue }
            var kept = neighbors.filter { decayed($0.value, at: now) > Self.epsilon }
            if kept.count > Self.maximumNeighborsPerNode {
                let strongest = kept
                    .sorted { decayed($0.value, at: now) > decayed($1.value, at: now) }
                    .prefix(Self.maximumNeighborsPerNode)
                kept = Dictionary(uniqueKeysWithValues: strongest.map { ($0.key, $0.value) })
            }
            if kept.isEmpty { adjacency.removeValue(forKey: node) } else { adjacency[node] = kept }
        }
    }
}
