import Foundation
import OpenTuneCore

struct SearchCandidateMerger: Sendable {
    func merge(_ existing: SearchCandidate, _ incoming: SearchCandidate) -> SearchCandidate {
        let keepsExisting = preference(existing) >= preference(incoming)
        let primary = keepsExisting ? existing : incoming
        let secondary = keepsExisting ? incoming : existing
        var merged = primary
        merged.entity = mergedEntity(primary.entity, secondary.entity)
        merged.sources = existing.sources.union(incoming.sources)
        switch (existing.providerRank, incoming.providerRank) {
        case let (a?, b?): merged.providerRank = min(a, b)
        case let (a?, nil): merged.providerRank = a
        case let (nil, b): merged.providerRank = b
        }
        merged.providerMarkedTop = existing.providerMarkedTop || incoming.providerMarkedTop
        merged.lyricSnippet = primary.lyricSnippet ?? secondary.lyricSnippet
        merged.lyricMatchQuality = maximum(existing.lyricMatchQuality, incoming.lyricMatchQuality)
        merged.semanticScore = maximum(existing.semanticScore, incoming.semanticScore)
        merged.signals = SearchPersonalSignals.merged(existing.signals, incoming.signals)
        return merged
    }

    private func maximum(_ lhs: Double?, _ rhs: Double?) -> Double? {
        switch (lhs, rhs) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b): return b
        }
    }

    private func preference(_ candidate: SearchCandidate) -> Int {
        var value = 0
        if candidate.entity.kind == .song {
            if candidate.signals.isDownloaded || candidate.sources.contains(.downloads) || candidate.entity.isLocalOnly {
                value += 300
            } else if candidate.signals.isInLibrary || candidate.sources.contains(.library) {
                value += 200
            }
        }
        value += Int(SearchRelevanceScorer.completeness(candidate.entity) * 40)
        value += Int(SearchRelevanceScorer.reliability(candidate) * 10)
        return value
    }

    private func mergedEntity(_ primary: SearchEntity, _ secondary: SearchEntity) -> SearchEntity {
        var entity = primary
        if (entity.artworkURL ?? "").isEmpty { entity.artworkURL = secondary.artworkURL }
        if (entity.albumName ?? "").isEmpty { entity.albumName = secondary.albumName }
        if entity.releaseYear == nil { entity.releaseYear = secondary.releaseYear }
        if (entity.genre ?? "").isEmpty { entity.genre = secondary.genre }
        if (entity.isrc ?? "").isEmpty { entity.isrc = secondary.isrc }
        if entity.durationMs <= 0 { entity.durationMs = secondary.durationMs }
        if entity.subtitle.isEmpty { entity.subtitle = secondary.subtitle }
        if entity.artistName.isEmpty { entity.artistName = secondary.artistName }
        if case var .song(song) = entity.payload, let other = secondary.song {
            if (song.thumbnailUrl ?? "").isEmpty { song.thumbnailUrl = other.thumbnailUrl }
            if (song.durationText ?? "").isEmpty { song.durationText = other.durationText }
            if (song.artistId ?? "").isEmpty { song.artistId = other.artistId }
            if (song.albumId ?? "").isEmpty { song.albumId = other.albumId }
            if (song.albumName ?? "").isEmpty { song.albumName = other.albumName }
            if (song.genre ?? "").isEmpty { song.genre = other.genre }
            if song.releaseYear == nil { song.releaseYear = other.releaseYear }
            if song.isExplicit == nil { song.isExplicit = other.isExplicit }
            entity.payload = .song(song)
        }
        return entity
    }
}
