import Foundation
import OpenTuneCore

struct SemanticSearchEngine: Sendable {
    private static let cancellationStride = 512
    private static let maximumPlaylistCandidates = 6

    private let expander = SemanticQueryExpander()
    private let seedMatcher = SemanticSeedMatcher()
    private let refiner = SemanticIntelligenceRefiner()

    init() {}

    static func releaseMemory() {
        SemanticLibraryIndexCache.shared.invalidate()
    }

    func plan(for query: SearchAnalyzedQuery, intent: SearchIntent) -> SemanticSearchPlan? {
        guard intent.usesSemanticSearch, !query.isEmpty else { return nil }
        let queries = intent.isLocalOnly ? [] : expander.remoteQueries(for: query, intent: intent)
        return SemanticSearchPlan(
            remoteQueries: queries,
            genres: query.genres,
            moods: query.moods,
            yearRange: query.yearRange,
            seedText: query.similarToText.flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    func enhancedPlan(_ plan: SemanticSearchPlan, query: SearchAnalyzedQuery) async -> SemanticSearchPlan {
        guard plan.seedText == nil, query.isNaturalLanguage, !plan.remoteQueries.isEmpty, !Task.isCancelled else { return plan }
        let additions = await refiner.additionalQueries(for: query, existing: plan.remoteQueries)
        guard !additions.isEmpty, !Task.isCancelled else { return plan }
        var enhanced = plan
        enhanced.remoteQueries.append(contentsOf: additions)
        return enhanced
    }

    func localCandidates(
        for plan: SemanticSearchPlan, query: SearchAnalyzedQuery, library: SearchLibrarySnapshot, limit: Int
    ) -> [SearchCandidate] {
        guard limit > 0 else { return [] }
        if let seed = plan.seedText {
            guard let index = SemanticLibraryIndexCache.shared.index(for: library, scope: query.scopeHint) else { return [] }
            return seedMatcher.matches(seed: seed, in: index, limit: limit).map {
                candidate(for: $0.song, score: $0.score, library: library)
            }
        }
        let matcher = SemanticMetadataMatcher(plan: plan, descriptiveTokens: expander.descriptiveTokens(for: query))
        guard !matcher.isEmpty else { return [] }
        let allowsSongs = query.typeHint == nil || query.typeHint == .song
        let allowsPlaylists = (query.typeHint == nil || query.typeHint == .playlist) && matcher.hasTextCriteria
            && query.scopeHint != .downloads && query.scopeHint != .liked && query.scopeHint != .recentlyPlayed
        var context: [String: String] = [:]
        var playlistMatches: [(playlist: LocalPlaylist, score: Double)] = []
        if matcher.hasTextCriteria {
            for playlist in library.playlists {
                if Task.isCancelled { return [] }
                let text = SemanticMetadataMatcher.padded(playlist.name + " " + (playlist.description ?? ""))
                guard matcher.touches(text) else { continue }
                for song in playlist.songs { context[song.videoId, default: " "] += text.dropFirst() }
                if allowsPlaylists, !playlist.songs.isEmpty,
                   let score = matcher.score(.init(context: text), releaseYear: nil, yearPolicy: .whenKnown) {
                    playlistMatches.append((playlist, score))
                }
            }
        }
        var scored: [(song: Song, score: Double)] = []
        if allowsSongs {
            guard let index = SemanticLibraryIndexCache.shared.index(for: library, scope: query.scopeHint) else { return [] }
            for (position, song) in index.songs.enumerated() {
                if position % Self.cancellationStride == 0, Task.isCancelled { return [] }
                if let range = matcher.yearRange {
                    guard let year = song.releaseYear, range.contains(year) else { continue }
                }
                let entry = index.entries[position]
                let score = matcher.score(
                    .init(genre: entry.genreText, title: entry.titleText, album: entry.albumText, context: context[song.videoId] ?? " "),
                    releaseYear: song.releaseYear, yearPolicy: .required
                )
                if let score { scored.append((song, score)) }
            }
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let lhsPlays = library.playCounts[lhs.song.videoId] ?? 0
            let rhsPlays = library.playCounts[rhs.song.videoId] ?? 0
            return lhsPlays == rhsPlays ? lhs.song.videoId < rhs.song.videoId : lhsPlays > rhsPlays
        }
        playlistMatches.sort { $0.score == $1.score ? $0.playlist.id < $1.playlist.id : $0.score > $1.score }
        var candidates = playlistMatches.prefix(min(Self.maximumPlaylistCandidates, limit)).map {
            SearchCandidate(
                entity: SearchEntity(localPlaylist: $0.playlist), source: .semantic, semanticScore: $0.score,
                signals: SearchPersonalSignals(isInLibrary: true)
            )
        }
        var seen = Set<String>()
        for entry in scored where candidates.count < limit && seen.insert(entry.song.videoId).inserted {
            candidates.append(candidate(for: entry.song, score: entry.score, library: library))
        }
        return candidates
    }

    func scored(_ candidates: [SearchCandidate], plan: SemanticSearchPlan, query: SearchAnalyzedQuery) -> [SearchCandidate] {
        guard !candidates.isEmpty else { return candidates }
        let matcher = SemanticMetadataMatcher(plan: plan, descriptiveTokens: expander.descriptiveTokens(for: query))
        let seed = plan.seedText.map(SearchText.normalizedKey)
        let seedTokens = seed.map(SearchText.tokens(ofNormalized:)) ?? []
        guard seed != nil || !matcher.isEmpty else { return candidates }
        var result = candidates
        for index in result.indices {
            if index % Self.cancellationStride == 0, Task.isCancelled { return candidates }
            let entity = result[index].entity
            var score: Double?
            if let seed {
                if SearchText.artistComponents(entity.artistName).contains(seed) {
                    score = entity.kind == .artist ? 0.7 : 0.55
                } else if !seedTokens.isEmpty {
                    let text = SearchText.tokens([entity.title, entity.albumName ?? "", entity.subtitle].joined(separator: " "))
                    if SearchText.containsTokenSequence(seedTokens, in: text) { score = 0.45 }
                }
            } else {
                score = matcher.score(
                    .init(
                        genre: SemanticMetadataMatcher.padded(entity.genre),
                        title: SemanticMetadataMatcher.padded(entity.title),
                        album: SemanticMetadataMatcher.padded((entity.albumName ?? "") + " " + entity.subtitle)
                    ),
                    releaseYear: entity.releaseYear, yearPolicy: .whenKnown
                )
            }
            switch (result[index].semanticScore, score) {
            case let (existing?, new?): result[index].semanticScore = max(existing, new)
            case let (nil, new?): result[index].semanticScore = new
            default: break
            }
        }
        return result
    }

    private func candidate(for song: Song, score: Double, library: SearchLibrarySnapshot) -> SearchCandidate {
        SearchCandidate(
            entity: SearchEntity(song: song), source: .semantic, semanticScore: score,
            signals: SearchPersonalSignals(
                isInLibrary: true,
                isLiked: library.likedIDs.contains(song.videoId),
                isDownloaded: library.downloadedIDs.contains(song.videoId),
                playCount: library.playCounts[song.videoId] ?? 0,
                lastPlayedAt: library.lastPlayed[song.videoId]
            )
        )
    }
}
