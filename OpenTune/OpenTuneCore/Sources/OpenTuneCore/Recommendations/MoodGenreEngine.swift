import Foundation

// Mood / genre recommendations: expands from the seed song's genre and the
// playlist's dominant genre, scored for the current time-of-day mood.
// This engine calls into MoodStation / MoodStationEngine — it reuses their
// query planning (MoodStationEngine.queries) and scoring (MoodStation.score)
// and does not duplicate their keyword, energy or tempo internals. The mood
// kind comes from MoodStationKind.suggested(forHour:). Candidates come only
// from the catalog source (mood queries + radio after the seed); an empty or
// failing catalog yields an empty result, never fabricated tracks.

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

        var genreQueries: [String] = []
        if let genre = dominantGenre(in: context) {
            genreQueries = ["\(genre) essentials", "\(genre) \(kind.queryWord)"]
        }
        let moodQueries = MoodStationEngine.queries(for: station, memory: memory, round: 0)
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

        var scored: [(song: Song, score: Double)] = []
        var seenIds = Set<String>()
        for song in candidates where !song.videoId.isEmpty && seenIds.insert(song.videoId).inserted {
            scored.append((song, station.score(for: song, analysis: nil, memory: memory, now: now)))
        }
        scored.sort { $0.score == $1.score ? $0.song.videoId < $1.song.videoId : $0.score > $1.score }

        var ranked = scored.map(\.song)
        if let store = libraryStore {
            let profile = RecommendationEngine.buildTasteProfile(from: store, now: now)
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
