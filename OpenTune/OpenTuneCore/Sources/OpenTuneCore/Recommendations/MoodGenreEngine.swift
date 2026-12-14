import Foundation

public struct MoodGenreRecommendationEngine: MusicRecommendationEngine, Sendable {
    public var id: String { "mood-genre" }
    public var displayName: String { "Mood & Genre" }

    private let catalog: any RecommendationCatalogSource
    private let libraryStore: LibraryStore?
    private let memoryOverride: MusicMemorySnapshot?
    private let fixedNow: Date?

    public init(
        catalog: any RecommendationCatalogSource = InnertubeRecommendationSource(),
        libraryStore: LibraryStore? = nil,
        memory: MusicMemorySnapshot? = nil,
        now: Date? = nil
    ) {
        self.catalog = catalog
        self.libraryStore = libraryStore
        self.memoryOverride = memory
        self.fixedNow = now
    }

    public func recommend(context: RecommendationContext, limit: Int) async throws -> [Song] {
        RecommendationPrivacy.assertLocalOnly(context: context)
        try Task.checkCancellation()
        guard limit > 0 else { return [] }
        let now = fixedNow ?? Date()
        let memory: MusicMemorySnapshot
        if let memoryOverride {
            memory = memoryOverride
        } else {
            memory = await MusicMemoryStore.shared.snapshot()
        }

        let hour = Calendar.current.component(.hour, from: now)
        let kind = MoodStationKind.suggested(forHour: hour)
        let station = MoodStation.builtIn(kind)

        // Time of day alone is not permission to steer open-ended picks toward
        // study, lo-fi or relaxing music. Mood language participates only when
        // the active context or positive listening history already contains it.
        let contextSongs = [context.seedSong] + context.playlistSongs
        let moodAllowed = RecommendationMoodEvidence.allowsImplicitMood(
            kind,
            memory: memory,
            contextSongs: contextSongs
        )
        let hasTaste = memory.isEnabled && (!memory.isEmpty || !memory.genreAffinity.isEmpty)

        var genreQueries: [String] = []
        if let genre = dominantGenre(in: context) ?? memory.topGenres(limit: 1).first {
            genreQueries = hasTaste
                ? ["\(genre) essentials", "\(genre) hits"]
                : ["\(genre) essentials"]
            if moodAllowed {
                genreQueries.append("\(genre) \(kind.queryWord)")
            }
        }
        let moodQueries = moodAllowed ? MoodStationEngine.queries(for: station, memory: memory, round: 0) : []
        var seenQueries = Set<String>()
        let searchQueries = (genreQueries + moodQueries).filter { seenQueries.insert($0.lowercased()).inserted }

        var candidates: [Song] = []
        for query in searchQueries.prefix(4) {
            if let found = try? await catalog.searchSongs(query) {
                candidates.append(contentsOf: found)
            }
            try Task.checkCancellation()
        }
        if let radio = try? await catalog.radio(after: context.seedSong) {
            candidates.append(contentsOf: radio)
        }

        var scored: [(song: Song, score: Double, order: Int)] = []
        var seenIds = Set<String>()
        let seedArtist = MusicMemorySnapshot.artistKey(for: context.seedSong)
        let contextGenreKeys = Set(contextSongs.compactMap { $0.genre }.map(MusicMemorySnapshot.key))
        for (order, song) in candidates.enumerated() where !song.videoId.isEmpty && seenIds.insert(song.videoId).inserted {
            let score: Double
            if moodAllowed {
                let moodScore = station.score(for: song, analysis: nil, memory: memory, now: now)
                score = hasTaste
                    ? memory.preference(for: song, now: now) * 0.6 + moodScore * 0.4
                    : moodScore
            } else {
                var contextual = 0.45
                if MusicMemorySnapshot.artistKey(for: song) == seedArtist { contextual += 0.2 }
                if let genre = song.genre, contextGenreKeys.contains(MusicMemorySnapshot.key(genre)) { contextual += 0.2 }
                let preference = memory.preference(for: song, now: now)
                score = hasTaste ? preference * 0.7 + contextual * 0.3 : contextual
            }
            scored.append((song, score, order))
        }
        scored.sort {
            if abs($0.score - $1.score) > 1e-9 { return $0.score > $1.score }
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.song.videoId < $1.song.videoId
        }

        var ranked = scored.map(\.song)
        if let store = libraryStore {
            let profile = RecommendationEngine.mergedTasteProfile(from: store, memory: memory, now: now)
            ranked = RecommendationEngine.filterNewRecommendations(ranked, excluding: profile)
        }
        return RecommendationEngineSupport.finalize(ranked, context: context, limit: limit)
    }

    private func dominantGenre(in context: RecommendationContext) -> String? {
        var counts: [String: Int] = [:]
        for song in context.playlistSongs {
            guard let genre = song.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty else { continue }
            counts[genre, default: 0] += 1
        }
        if let top = counts.max(by: { $0.value < $1.value })?.key { return top }
        return context.seedSong.genre?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
