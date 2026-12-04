import Foundation

/// A weighted relationship between two music entities. Edges are added
/// from real catalog relations and real user behaviour; nothing is
/// inferred from unrelated data.
public struct MusicRelationshipEdge: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        case artistCatalogRelation
        case genreRelation
        case albumRelation
        case userCoOccurrence
        case userRepeat
    }

    public var source: String
    public var target: String
    public var kind: Kind
    public var weight: Double
    public var observations: Int
    public var lastObservedAt: Date

    public init(
        source: String,
        target: String,
        kind: Kind,
        weight: Double,
        observations: Int,
        lastObservedAt: Date
    ) {
        self.source = source
        self.target = target
        self.kind = kind
        self.weight = weight.isFinite ? max(0, weight) : 0
        self.observations = max(0, observations)
        self.lastObservedAt = lastObservedAt
    }
}

/// The relationship graph used for related-entity retrieval, discovery
/// and explanations. Bounded: the strongest edges survive pruning, so the
/// graph cannot grow without limit.
public actor MusicRelationshipGraph {
    private var edges: [String: MusicRelationshipEdge] = [:]
    private let capacity: Int

    public init(capacity: Int = 50_000) {
        self.capacity = max(1_000, capacity)
    }

    private func key(_ source: String, _ target: String, _ kind: MusicRelationshipEdge.Kind) -> String {
        "\(kind.rawValue)|\(source)|\(target)"
    }

    /// Records (or strengthens) one relationship. Weights stay in [0, 1]
    /// via an exponential moving average.
    public func relate(
        _ source: String,
        to target: String,
        kind: MusicRelationshipEdge.Kind,
        weight: Double,
        at date: Date = Date()
    ) {
        guard !source.isEmpty, !target.isEmpty, source != target,
              weight.isFinite, weight > 0 else { return }
        let identifier = key(source, target, kind)
        let existing = edges[identifier]
        let observations = (existing?.observations ?? 0) + 1
        let blended: Double
        if let existing {
            let rate = 0.3
            blended = min(max(existing.weight + rate * (min(weight, 1) - existing.weight), 0), 1)
        } else {
            blended = min(weight, 1)
        }
        edges[identifier] = MusicRelationshipEdge(
            source: source,
            target: target,
            kind: kind,
            weight: blended,
            observations: observations,
            lastObservedAt: date
        )
        if edges.count > capacity { prune() }
    }

    public func edges(from source: String, kind: MusicRelationshipEdge.Kind? = nil, limit: Int = 25) -> [MusicRelationshipEdge] {
        edges.values
            .filter { $0.source == source && (kind == nil || $0.kind == kind) }
            .sorted {
                if $0.weight != $1.weight { return $0.weight > $1.weight }
                return $0.target < $1.target
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    public func neighbors(of source: String, kind: MusicRelationshipEdge.Kind? = nil, limit: Int = 25) -> [String] {
        edges(from: source, kind: kind, limit: limit).map(\.target)
    }

    public func weight(from source: String, to target: String, kind: MusicRelationshipEdge.Kind) -> Double {
        edges[key(source, target, kind)]?.weight ?? 0
    }

    public var edgeCount: Int { edges.count }

    public func removeAll() {
        edges.removeAll()
    }

    /// Removes edges that involve an entity (used when the user forgets an
    /// artist, album or genre).
    public func forget(_ entityKey: String) {
        edges = edges.filter { !$0.value.source.contains(entityKey) && !$0.value.target.contains(entityKey) }
    }

    private func prune() {
        let keep = edges
            .sorted {
                let left = $0.value.weight * log1p(Double($0.value.observations))
                let right = $1.value.weight * log1p(Double($1.value.observations))
                if left != right { return left > right }
                return $0.key < $1.key
            }
            .prefix(capacity)
        edges = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }
}
