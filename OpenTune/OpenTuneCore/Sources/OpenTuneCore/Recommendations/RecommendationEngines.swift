import Foundation

// Shared registry for the pluggable recommendation engines.
//
// The contract lives in writer (c)'s canonical files —
// Recommendations/MusicRecommendationEngine.swift (the protocol) and
// Recommendations/RecommendationContext.swift (the sanitized context).
// This file defines neither; it only registers the engines and holds the
// shared finalize helper every engine uses.
//
// EXTENSION POINT: a future engine conforms to MusicRecommendationEngine from
// any language via a Swift wrapper — the protocol is the only contract the
// system depends on. The native C engine is registered below:
// `NativeTasteEngine` (SPM C target `CNativeRecommendations` + Swift
// wrapper), last in merge order.
// The After Playlist default (Recommended, Dylan's decision 2026-12-03) is
// system-level state and needs no action in this file.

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
