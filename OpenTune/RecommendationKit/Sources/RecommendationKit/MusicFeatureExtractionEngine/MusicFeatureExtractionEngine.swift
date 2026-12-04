import Foundation
import RecommendationNative

/// Numeric features derived only from metadata the catalog actually
/// provides. `presence` records which values are real, so a missing
/// genre or duration is never replaced by a fabricated value.
public struct TrackFeatures: Hashable, Codable, Sendable {
    public var durationSeconds: Double
    public var tempoBucket: Double
    public var energyBucket: Double
    public var decade: Double
    public var isDownloaded: Bool
    public var isLiked: Bool
    public var hasGenre: Bool
    public var hasArtist: Bool
    public var hasAlbum: Bool
    public var hasDuration: Bool
    public var hasReleaseYear: Bool

    public init(
        durationSeconds: Double = 0,
        tempoBucket: Double = 0,
        energyBucket: Double = 0,
        decade: Double = 0,
        isDownloaded: Bool = false,
        isLiked: Bool = false,
        hasGenre: Bool = false,
        hasArtist: Bool = false,
        hasAlbum: Bool = false,
        hasDuration: Bool = false,
        hasReleaseYear: Bool = false
    ) {
        self.durationSeconds = durationSeconds.isFinite ? max(0, durationSeconds) : 0
        self.tempoBucket = tempoBucket.isFinite ? min(max(tempoBucket, 0), 1) : 0
        self.energyBucket = energyBucket.isFinite ? min(max(energyBucket, 0), 1) : 0
        self.decade = decade.isFinite ? decade : 0
        self.isDownloaded = isDownloaded
        self.isLiked = isLiked
        self.hasGenre = hasGenre
        self.hasArtist = hasArtist
        self.hasAlbum = hasAlbum
        self.hasDuration = hasDuration
        self.hasReleaseYear = hasReleaseYear
    }

    public var vector: [Double] {
        [
            hasDuration ? min(1, durationSeconds / 600) : 0,
            tempoBucket,
            energyBucket,
            hasReleaseYear ? decade : 0,
            isDownloaded ? 1 : 0,
            isLiked ? 1 : 0,
            hasGenre ? 1 : 0,
            hasArtist ? 1 : 0,
            hasAlbum ? 1 : 0,
        ]
    }
}

public enum MusicFeatureExtractionEngine {
    /// Extracts features from catalog metadata and an optional acoustic
    /// analysis. An absent analysis leaves the acoustic buckets at zero
    /// with the mask flags telling the caller they are unknown.
    public static func features(
        for item: MusicItem,
        analysis: RKAudioFeatures? = nil
    ) -> TrackFeatures {
        let durationKnown = item.durationSeconds > 0
        let releaseKnown = item.releaseYear != nil
        let decade = item.releaseYear.map { min(1, max(0, (Double($0) - 1950) / 80)) } ?? 0
        var tempo = 0.0
        var energy = 0.0
        if let analysis, analysis.analyzed_frames > 0 {
            if analysis.tempo_bpm > 0 {
                tempo = min(1, max(0, (analysis.tempo_bpm - 50) / 150))
            }
            energy = min(1, max(0, analysis.rms * 3 + analysis.spectral_flux))
        }
        return TrackFeatures(
            durationSeconds: item.durationSeconds,
            tempoBucket: tempo,
            energyBucket: energy,
            decade: decade,
            isDownloaded: item.isDownloaded,
            isLiked: item.isLiked,
            hasGenre: item.genreKey.isEmpty == false,
            hasArtist: item.artistKey.isEmpty == false,
            hasAlbum: item.albumKey.isEmpty == false,
            hasDuration: durationKnown,
            hasReleaseYear: releaseKnown
        )
    }

    /// Cosine similarity of two feature vectors, in [-1, 1], from the C
    /// kernel. Zero for a zero vector rather than a fabricated match.
    public static func similarity(_ left: TrackFeatures, _ right: TrackFeatures) -> Double {
        let a = left.vector
        let b = right.vector
        return a.withUnsafeBufferPointer { pointerA in
            b.withUnsafeBufferPointer { pointerB in
                rk_cosine_similarity(pointerA.baseAddress, pointerB.baseAddress, a.count)
            }
        }
    }
}
