import Foundation

public enum RecommendationEngines {
    public static func `default`(
        catalog: any RecommendationCatalogSource = InnertubeRecommendationSource(),
        libraryStore: LibraryStore? = nil,
        memory: MusicMemorySnapshot? = nil,
        now: Date? = nil
    ) -> [any MusicRecommendationEngine] {
        let engines: [any MusicRecommendationEngine] = [
            SimilarityRecommendationEngine(catalog: catalog, libraryStore: libraryStore),
            HistoryTasteRecommendationEngine(catalog: catalog, libraryStore: libraryStore, memory: memory, now: now),
            MoodGenreRecommendationEngine(catalog: catalog, libraryStore: libraryStore, memory: memory, now: now),
            RediscoveryRecommendationEngine(libraryStore: libraryStore, now: now),
            DJContextRecommendationEngine(catalog: catalog, libraryStore: libraryStore, memory: memory, now: now),
            NativeTasteEngine(catalog: catalog, libraryStore: libraryStore, memory: memory, now: now),
        ]
        return engines
    }
}

enum RecommendationEngineSupport {
    static func excludedIds(for context: RecommendationContext) -> Set<String> {
        var ids = context.excludedVideoIds
        ids.insert(context.seedSong.videoId)
        for song in context.playlistSongs {
            ids.insert(song.videoId)
        }
        return ids
    }

    static func finalize(_ candidates: [Song], context: RecommendationContext, limit: Int) -> [Song] {
        guard limit > 0 else { return [] }
        let excluded = excludedIds(for: context)
        var seen = Set<String>()
        var result: [Song] = []
        for song in candidates {
            guard !song.videoId.isEmpty, !song.isLocalTrack else { continue }
            guard !excluded.contains(song.videoId) else { continue }
            guard seen.insert(song.videoId).inserted else { continue }
            result.append(song)
            if result.count >= limit { break }
        }
        return result
    }
}
