import Foundation

/// The feature order is part of the native ABI contract: it must match
/// `RK_FEATURE_COUNT` and the documented order in
/// `RecommendationRankingCXX.h`.
public enum ScoringFeature: Int, CaseIterable, Hashable, Sendable {
    case artistAffinity = 0
    case genreAffinity = 1
    case albumAffinity = 2
    case trackAffinity = 3
    case recency = 4
    case play = 5
    case skip = 6
    case liked = 7
    case downloaded = 8
    case durationFit = 9
    case seedArtist = 10
    case seedGenre = 11
    case context = 12
    case temporal = 13
    case similarity = 14
    case sequence = 15
    case negative = 16
    case novelty = 17
}

/// A numeric description of one candidate under one request. The values
/// are computed from learned state and real catalog information; every
/// feature is finite and in its documented range.
public struct RecommendationFeatureVector: Hashable, Sendable, Codable {
    public static let count = 18
    public var values: [Double]

    /// A zero vector: no evidence yet.
    public init() {
        self.init(values: [])
    }

    public init(values: [Double]) {
        if values.count == Self.count {
            self.values = values.map { $0.isFinite ? $0 : 0 }
        } else if values.count > Self.count {
            self.values = Array(values.prefix(Self.count)).map { $0.isFinite ? $0 : 0 }
        } else {
            self.values = values.map { $0.isFinite ? $0 : 0 }
            + [Double](repeating: 0, count: Self.count - values.count)
        }
    }

    public init(_ pairs: [(ScoringFeature, Double)]) {
        var values = [Double](repeating: 0, count: Self.count)
        for pair in pairs {
            values[pair.0.rawValue] = pair.1.isFinite ? pair.1 : 0
        }
        self.values = values
    }

    public subscript(_ feature: ScoringFeature) -> Double {
        get { values[feature.rawValue] }
        set { values[feature.rawValue] = newValue.isFinite ? newValue : 0 }
    }

    public func value(for feature: ScoringFeature) -> Double { values[feature.rawValue] }

    /// Confidence-weighted distance to another candidate's features, used
    /// by the diversity pass to avoid near duplicates.
    public func distance(to other: RecommendationFeatureVector) -> Double {
        guard other.values.count == values.count else { return 1 }
        var sum = 0.0
        for index in 0..<values.count {
            let delta = values[index] - other.values[index]
            sum += delta * delta
        }
        return sqrt(sum).isFinite ? sqrt(sum) / sqrt(Double(values.count)) : 0
    }
}
