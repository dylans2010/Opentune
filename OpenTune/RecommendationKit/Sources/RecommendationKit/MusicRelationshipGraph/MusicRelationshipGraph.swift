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
    private var lastTrackBySession: [UUID: String] = [:]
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
        lastTrackBySession.removeAll()
    }

    /// Builds real edges from one listening event: track→artist,
    /// artist→album and track→genre relations, plus a co-occurrence
    /// edge with the previous track of the same playback session.
    /// Passive events add the same catalog relations but no
    /// co-occurrence, so a queue playing alone does not manufacture
    /// relationships between unrelated tracks.
    public func observe(_ event: ListeningEvent) {
        guard event.item.isTrack else { return }
        let item = event.item
        if !item.artistKey.isEmpty {
            relate(item.id, to: item.artistKey, kind: .userRepeat, weight: 0.6, at: event.occurredAt)
        }
        if !item.albumKey.isEmpty, !item.artistKey.isEmpty {
            relate(item.albumKey, to: item.artistKey, kind: .albumRelation, weight: 0.4, at: event.occurredAt)
        }
        if !item.genreKey.isEmpty {
            relate(item.id, to: item.genreKey, kind: .genreRelation, weight: 0.3, at: event.occurredAt)
        }
        let previous = lastTrackBySession[event.sessionID]
        lastTrackBySession[event.sessionID] = item.id
        if lastTrackBySession.count > 128 {
            let stale = lastTrackBySession
                .sorted { $0.key.uuidString < $1.key.uuidString }
                .prefix(lastTrackBySession.count - 128)
                .map(\.key)
            for key in stale { lastTrackBySession.removeValue(forKey: key) }
        }
        guard event.origin == .user, let previous, previous != item.id else { return }
        relate(previous, to: item.id, kind: .userCoOccurrence, weight: 0.2, at: event.occurredAt)
    }

    /// Builds catalog edges from real catalog metadata: album→artist,
    /// artist→genre and track→album. Items without a value contribute
    /// nothing rather than a guessed relation.
    public func observeCatalog(_ items: [MusicItem], at date: Date = Date()) {
        for item in items {
            if !item.albumKey.isEmpty, !item.artistKey.isEmpty {
                relate(item.albumKey, to: item.artistKey, kind: .albumRelation, weight: 0.3, at: date)
            }
            if !item.artistKey.isEmpty, !item.genreKey.isEmpty {
                relate(item.artistKey, to: item.genreKey, kind: .artistCatalogRelation, weight: 0.3, at: date)
            }
            if item.isTrack, !item.id.isEmpty, !item.albumKey.isEmpty {
                relate(item.id, to: item.albumKey, kind: .albumRelation, weight: 0.2, at: date)
            }
        }
    }

    /// Removes edges that involve an entity (used when the user forgets an
    /// artist, album or genre). Entity keys are compared by exact
    /// component, so forgetting `name:a` never removes `name:ac`.
    public func forget(_ entityKey: String) {
        guard !entityKey.isEmpty else { return }
        edges = edges.filter { edge in
            !Self.components(of: edge.value.source).contains(entityKey)
                && !Self.components(of: edge.value.target).contains(entityKey)
        }
    }

    private static func components(of key: String) -> Set<String> {
        Set(key.split(separator: "|").map(String.init))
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
