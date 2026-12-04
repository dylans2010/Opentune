import Foundation

// DJ-context recommendations: queue-context picks that fit the current
// session. The engine builds a DJIntent from the context itself — the seed
// and playlist artists/genres, plus the time-of-day mood — and seeds from
// the same planner the DJ uses, DJEngine.searchQueries, combined with radio
// after the seed. DJReason / DJPick text is produced by the DJ session at
// pick time (DJEngine.reason); this engine does not invent reasons, it only
// resolves the DJ planner's queries against the catalog. Every returned
// song is catalog-resolved; an empty or failing catalog yields an empty
// result, never a fabricated track.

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
        let mood = MoodStationKind.suggested(forHour: hour)
        var genres: [String] = []
        var artists: [String] = []
        for song in [context.seedSong] + context.playlistSongs {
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

        var scored: [(song: Song, score: Double)] = []
        var seenIds = Set<String>()
        for song in candidates where !song.videoId.isEmpty && seenIds.insert(song.videoId).inserted {
            let preference = memory.preference(for: song, now: now)
            let moodScore = mood.localScore(for: song, analysis: nil, memory: memory, now: now)
            scored.append((song, 0.7 * preference + 0.3 * moodScore))
        }
        scored.sort { $0.score == $1.score ? $0.song.videoId < $1.song.videoId : $0.score > $1.score }

        var ranked = scored.map(\.song)
        if let store = libraryStore {
            let profile = RecommendationEngine.buildTasteProfile(from: store, now: now)
            ranked = RecommendationEngine.filterNewRecommendations(ranked, excluding: profile)
        }
        return RecommendationEngineSupport.finalize(ranked, context: context, limit: limit)
    }
}
