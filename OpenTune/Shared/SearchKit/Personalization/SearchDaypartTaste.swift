import Foundation

/// Coarse time-of-day buckets used for daypart-aware personalization.
enum SearchDaypart: String, Codable, Hashable, Sendable, CaseIterable {
    case night
    case morning
    case midday
    case afternoon
    case evening
    case lateEvening

    static func at(_ date: Date, calendar: Calendar = .current) -> SearchDaypart {
        switch calendar.component(.hour, from: date) {
        case 5..<11: return .morning
        case 11..<14: return .midday
        case 14..<18: return .afternoon
        case 18..<22: return .evening
        case 22..<24: return .lateEvening
        default: return .night
        }
    }

    /// Adjacent buckets with their blend weight, so signals recorded near a
    /// boundary still influence the neighbouring part of the day.
    var neighbors: [(SearchDaypart, Double)] {
        let order = SearchDaypart.allCases
        guard let index = order.firstIndex(of: self) else { return [] }
        return [
            (order[(index + order.count - 1) % order.count], 0.35),
            (order[(index + 1) % order.count], 0.35)
        ]
    }
}

/// Per-daypart taste vectors: each bucket accumulates entity-kind and artist
/// counters with exponential decay, so "evening music" can differ from
/// "morning music" without crossing over.
struct SearchDaypartTaste: Codable, Sendable {
    struct Bucket: Codable, Sendable {
        var kindCounts: [SearchEntityKind: Double] = [:]
        var artistCounts: [String: Double] = [:]
        var updatedAt: Date = .distantPast

        private enum CodingKeys: String, CodingKey {
            case kindCounts
            case artistCounts
            case updatedAt
        }

        init() {}

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            kindCounts = try container.decodeIfPresent([SearchEntityKind: Double].self, forKey: .kindCounts) ?? [:]
            artistCounts = try container.decodeIfPresent([String: Double].self, forKey: .artistCounts) ?? [:]
            updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        }
    }

    static let defaultHalfLife: TimeInterval = 30 * 24 * 3600

    var halfLife: TimeInterval
    private(set) var buckets: [SearchDaypart: Bucket]

    init(halfLife: TimeInterval = SearchDaypartTaste.defaultHalfLife, buckets: [SearchDaypart: Bucket] = [:]) {
        self.halfLife = max(halfLife, 3600)
        self.buckets = buckets
    }

    private enum CodingKeys: String, CodingKey {
        case halfLife
        case buckets
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            halfLife: try container.decodeIfPresent(TimeInterval.self, forKey: .halfLife) ?? Self.defaultHalfLife,
            buckets: try container.decodeIfPresent([SearchDaypart: Bucket].self, forKey: .buckets) ?? [:]
        )
    }

    private func decayFactor(from past: Date, to now: Date) -> Double {
        exp(-log(2) * max(0, now.timeIntervalSince(past)) / halfLife)
    }

    mutating func record(
        kind: SearchEntityKind,
        artists: [String] = [],
        weight: Double = 1,
        at now: Date = Date(),
        calendar: Calendar = .current
    ) {
        let daypart = SearchDaypart.at(now, calendar: calendar)
        var bucket = buckets[daypart] ?? Bucket()
        let factor = decayFactor(from: bucket.updatedAt, to: now)
        bucket.kindCounts = bucket.kindCounts.mapValues { $0 * factor }
        bucket.artistCounts = bucket.artistCounts.mapValues { $0 * factor }
        bucket.kindCounts[kind, default: 0] += weight
        for artist in artists {
            let key = SearchText.normalizedKey(artist)
            guard !key.isEmpty else { continue }
            bucket.artistCounts[key, default: 0] += weight
        }
        bucket.updatedAt = now
        buckets[daypart] = bucket
    }

    /// Share of selections this kind holds around `now`, in `[0, 1]`.
    func kindAffinity(for kind: SearchEntityKind, at now: Date = Date(), calendar: Calendar = .current) -> Double {
        blendedCounts(at: now, calendar: calendar) { $0.kindCounts }
            .share(for: kind)
    }

    /// Share of selections this artist holds around `now`, in `[0, 1]`.
    func artistAffinity(for artist: String, at now: Date = Date(), calendar: Calendar = .current) -> Double {
        let key = SearchText.normalizedKey(artist)
        guard !key.isEmpty else { return 0 }
        return blendedCounts(at: now, calendar: calendar) { $0.artistCounts }
            .share(for: key)
    }

    /// Combined personalization boost for an entity at `now`, in `[0, 1]`.
    func boost(for entity: SearchEntity, at now: Date = Date(), calendar: Calendar = .current) -> Double {
        let kind = kindAffinity(for: entity.kind, at: now, calendar: calendar)
        let artists = entity.kind == .artist
            ? [entity.title]
            : SearchText.artistComponents(entity.artistName)
        let artist = artists.reduce(0.0) { max($0, artistAffinity(for: $1, at: now, calendar: calendar)) }
        return min(1, 0.55 * kind + 0.45 * artist)
    }

    /// Decayed counts of the active bucket blended with its neighbours.
    private func blendedCounts<Key: Hashable>(
        at now: Date,
        calendar: Calendar,
        _ counts: (Bucket) -> [Key: Double]
    ) -> [Key: Double] {
        let daypart = SearchDaypart.at(now, calendar: calendar)
        var blended: [Key: Double] = [:]
        func absorb(_ part: SearchDaypart, weight: Double) {
            guard let bucket = buckets[part] else { return }
            let factor = decayFactor(from: bucket.updatedAt, to: now) * weight
            for (key, value) in counts(bucket) {
                blended[key, default: 0] += value * factor
            }
        }
        absorb(daypart, weight: 1)
        for (neighbor, weight) in daypart.neighbors {
            absorb(neighbor, weight: weight)
        }
        return blended
    }
}

private extension Dictionary where Key: Hashable, Value == Double {
    func share(for key: Key) -> Double {
        guard let value = self[key], value > 0 else { return 0 }
        let total = values.reduce(0, +)
        return total > 0 ? Swift.min(1, value / total) : 0
    }
}
