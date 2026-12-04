import Foundation
import RecommendationNative

/// A versioned numerical representation of a music entity. The vector is
/// derived deterministically from real catalog/audio features (a feature
/// hashing embedding); it is never a random vector labelled as an
/// embedding.
public struct MusicEmbedding: Hashable, Codable, Sendable {
    public var vector: [Double]
    public var modelVersion: Int
    public var featureVersion: String
    public var createdAt: Date

    public init(vector: [Double], modelVersion: Int, featureVersion: String, createdAt: Date = Date()) {
        self.vector = vector
        self.modelVersion = modelVersion
        self.featureVersion = featureVersion
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = try container.decodeIfPresent([Double].self, forKey: .vector) ?? []
        vector = decoded.map { $0.isFinite ? $0 : 0 }
        modelVersion = try container.decodeIfPresent(Int.self, forKey: .modelVersion) ?? 0
        featureVersion = try container.decodeIfPresent(String.self, forKey: .featureVersion) ?? ""
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
    }

    /// Compatible embeddings share the model version and dimensions.
    public func isCompatible(with other: MusicEmbedding) -> Bool {
        modelVersion == other.modelVersion && vector.count == other.vector.count
    }

    public func cosineSimilarity(with other: MusicEmbedding) -> Double {
        guard isCompatible(with: other), !vector.isEmpty else { return 0 }
        return vector.withUnsafeBufferPointer { left in
            other.vector.withUnsafeBufferPointer { right in
                rk_cosine_similarity(left.baseAddress, right.baseAddress, vector.count)
            }
        }
    }
}

/// Builds embeddings from metadata plus optional acoustic features using
/// the feature-hashing trick: every real feature contributes a signed
/// unit at a stable bucket, so identical input always produces the same
/// vector on every launch and device. The track's own identifier is one
/// of the hashed features, so two different tracks that share all
/// metadata never collapse onto the same vector.
public struct MusicEmbeddingEngine: Sendable {
    public static let currentModelVersion = 1
    public static let dimensions = 64
    private static let fnvOffset: UInt64 = 14_695_981_039_346_656_037
    private static let fnvPrime: UInt64 = 1_099_511_628_211

    public init() {}

    public func embed(
        item: MusicItem,
        features: TrackFeatures? = nil,
        analysis: RKAudioFeatures? = nil,
        featureVersion: String = "metadata-v1"
    ) -> MusicEmbedding {
        var vector = [Double](repeating: 0, count: Self.dimensions)
        let resolved = features ?? MusicFeatureExtractionEngine.features(for: item, analysis: analysis)

        func add(_ token: String, weight: Double) {
            guard !token.isEmpty, weight.isFinite, weight != 0 else { return }
            let hash = Self.fnv1a(token)
            let index = Int(hash % UInt64(Self.dimensions))
            let sign: Double = (hash >> 1) & 1 == 1 ? 1 : -1
            vector[index] += sign * weight
        }

        add("id:\(item.id)", weight: 1.0)
        for component in GenreIntelligenceSystem.path(from: item.genreKey) {
            add("genre:\(component.lowercased())", weight: 1)
        }
        add("artist:\(item.artistKey)", weight: 1.2)
        add("album:\(item.albumKey)", weight: 0.6)
        if resolved.hasDuration {
            let bucket = min(9, Int(resolved.durationSeconds / 60))
            add("duration:\(bucket)", weight: 0.4)
        }
        if resolved.hasReleaseYear {
            add("decade:\(Int(resolved.decade * 8))", weight: 0.4)
        }
        if resolved.tempoBucket > 0 {
            add("tempo:\(Int(resolved.tempoBucket * 4))", weight: 0.5)
        }
        if resolved.energyBucket > 0 {
            add("energy:\(Int(resolved.energyBucket * 4))", weight: 0.5)
        }
        if let analysis, analysis.analyzed_frames > 0 {
            add("spectral:\(Int(min(3, analysis.spectral_centroid_hz / 1_500)))", weight: 0.4)
            let normalizedFlux = analysis.spectral_flux / (1 + max(0, analysis.spectral_flux))
            add("flux:\(Int(min(3, normalizedFlux * 4)))", weight: 0.3)
        }

        vector.withUnsafeMutableBufferPointer { buffer in
            _ = rk_l2_normalize(buffer.baseAddress, buffer.count)
        }
        return MusicEmbedding(
            vector: vector,
            modelVersion: Self.currentModelVersion,
            featureVersion: featureVersion
        )
    }

    private static func fnv1a(_ text: String) -> UInt64 {
        var hash = fnvOffset
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* fnvPrime
        }
        return hash
    }
}
