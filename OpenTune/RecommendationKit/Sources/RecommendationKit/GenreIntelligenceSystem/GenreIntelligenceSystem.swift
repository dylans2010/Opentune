import Foundation

public struct GenreIntelligence: Hashable, Sendable {
    public var key: String
    public var path: [String]
    public var affinity: Double
    public var confidence: Double
    public var observations: Int

    public init(
        key: String,
        path: [String],
        affinity: Double,
        confidence: Double,
        observations: Int
    ) {
        self.key = key
        self.path = path
        self.affinity = affinity
        self.confidence = confidence
        self.observations = observations
    }
}

public enum GenreIntelligenceSystem {
    public static func path(from genreName: String) -> [String] {
        let normalized = genreName.replacingOccurrences(of: ">", with: "/")
        return normalized
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func describe(
        key: String,
        profile: UserMusicProfile,
        now: Date = Date()
    ) -> GenreIntelligence {
        let entry = profile.genres.entries[key]
        return GenreIntelligence(
            key: key,
            path: path(from: key),
            affinity: profile.genres.value(for: key, at: now),
            confidence: profile.genres.confidence(for: key, at: now),
            observations: entry?.observations ?? 0
        )
    }

    public static func topGenres(
        profile: UserMusicProfile,
        now: Date = Date(),
        limit: Int = 10
    ) -> [GenreIntelligence] {
        profile.genres.entries
            .map { describe(key: $0.key, profile: profile, now: now) }
            .filter { $0.affinity > 0.05 }
            .sorted {
                let left = $0.affinity * (0.5 + 0.5 * $0.confidence)
                let right = $1.affinity * (0.5 + 0.5 * $1.confidence)
                if left != right { return left > right }
                return $0.key < $1.key
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    public static func parentAffinity(
        for genre: GenreIntelligence,
        profile: UserMusicProfile,
        now: Date = Date()
    ) -> Double {
        guard let parent = genre.path.first, genre.path.count > 1 else { return 0 }
        return profile.genres.value(for: parent, at: now)
    }

    public static func dislikedGenres(
        profile: UserMusicProfile,
        minimumConfidence: Double = 0.35,
        now: Date = Date()
    ) -> Set<String> {
        Set(
            profile.genres.entries.filter {
                profile.genres.value(for: $0.key, at: now) <= -0.25
                    && profile.genres.confidence(for: $0.key, at: now) >= minimumConfidence
            }.map(\.key)
        )
    }
}
