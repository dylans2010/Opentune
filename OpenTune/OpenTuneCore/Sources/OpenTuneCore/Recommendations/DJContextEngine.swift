import Foundation

public struct DJContextRecommendationEngine: MusicRecommendationEngine, Sendable {
    public var id: String { "dj-context" }
    public var displayName: String { "DJ Context" }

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
        let suggestedMood = MoodStationKind.suggested(forHour: hour)
        let contextSongs = [context.seedSong] + context.playlistSongs
        let mood = RecommendationMoodEvidence.allowsImplicitMood(
            suggestedMood,
            memory: memory,
            contextSongs: contextSongs
        ) ? suggestedMood : nil
        var genres: [String] = []
        var artists: [String] = []
        for song in contextSongs {
            if let genre = song.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !genre.isEmpty,
               !genres.contains(where: { $0.caseInsensitiveCompare(genre) == .orderedSame }) {
                genres.append(genre)
            }
            let artist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            if !artist.isEmpty, !artists.contains(where: { $0.caseInsensitiveCompare(artist) == .orderedSame }) {
                artists.append(artist)
            }
        }
        let intent = DJIntent(action: .discover, mood: mood, genres: Array(genres.prefix(3)), artists: Array(artists.prefix(3)))
        let queries = DJEngine.searchQueries(for: intent, memory: memory, variation: 0)

        var candidates: [Song] = []
        for query in queries.prefix(3) {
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
        let contextArtistKeys = Set(contextSongs.map { MusicMemorySnapshot.artistKey(for: $0) })
        let contextGenreKeys = Set(contextSongs.compactMap { $0.genre }.map(MusicMemorySnapshot.key))
        for (order, song) in candidates.enumerated() where !song.videoId.isEmpty && seenIds.insert(song.videoId).inserted {
            let preference = memory.preference(for: song, now: now)
            if let mood {
                let moodScore = mood.localScore(for: song, analysis: nil, memory: memory, now: now)
                scored.append((song, 0.7 * preference + 0.3 * moodScore, order))
            } else {
                var contextual = 0.45
                if contextArtistKeys.contains(MusicMemorySnapshot.artistKey(for: song)) { contextual += 0.2 }
                if let genre = song.genre, contextGenreKeys.contains(MusicMemorySnapshot.key(genre)) { contextual += 0.2 }
                scored.append((song, 0.65 * preference + 0.35 * contextual, order))
            }
        }
        scored.sort {
            if abs($0.score - $1.score) > 1e-9 { return $0.score > $1.score }
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.song.videoId < $1.song.videoId
        }

        var ranked = scored.map(\.song)
        if let store = libraryStore {
            let profile = RecommendationEngine.buildTasteProfile(from: store, now: now)
            ranked = RecommendationEngine.filterNewRecommendations(ranked, excluding: profile)
        }
        return RecommendationEngineSupport.finalize(ranked, context: context, limit: limit)
    }
}
