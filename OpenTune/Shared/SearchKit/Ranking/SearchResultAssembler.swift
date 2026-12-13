import Foundation

extension SearchRankingEngine {
    static let sectionOrder: [SearchSectionKind] = [.songs, .artists, .albums, .playlists, .radio, .metadata, .lyrics]

    func assemble(
        _ ranked: [SearchRankedResult], query: SearchAnalyzedQuery, intent: SearchIntent, category: SearchCategory,
        configuration: SearchConfiguration
    ) -> (topResult: SearchRankedResult?, sections: [SearchSection]) {
        guard !ranked.isEmpty else { return (nil, []) }
        if category == .lyrics {
            let matches = ranked.filter { $0.entity.kind == .song && $0.candidate.lyricMatchQuality != nil }
            return (nil, matches.isEmpty ? [] : [SearchSection(kind: .lyrics, results: matches)])
        }
        if let kind = category.entityKind {
            let matches = ranked.filter { $0.entity.kind == kind }
            return (nil, matches.isEmpty ? [] : [SearchSection(kind: SearchSectionKind.kind(for: kind), results: matches)])
        }
        let top = ExactMatchEngine().topResult(
            from: ranked, query: query, intent: intent, category: category,
            minimumTier: configuration.topResultMinimumTier
        )
        var grouped: [SearchSectionKind: [SearchRankedResult]] = [:]
        for result in ranked where result.id != top?.id {
            grouped[Self.sectionKind(for: result), default: []].append(result)
        }
        var order = Self.sectionOrder
        if let listKind = intent.listKind {
            let first = SearchSectionKind.kind(for: listKind)
            order.removeAll { $0 == first }
            order.insert(first, at: 0)
        }
        let sections = order.compactMap { kind -> SearchSection? in
            guard let results = grouped[kind], !results.isEmpty else { return nil }
            return SearchSection(kind: kind, results: results)
        }
        return (top, sections)
    }

    static func sectionKind(for result: SearchRankedResult) -> SearchSectionKind {
        if result.entity.kind == .song, result.candidate.lyricMatchQuality != nil, result.tier >= .semantic {
            return .lyrics
        }
        return SearchSectionKind.kind(for: result.entity.kind)
    }
}
