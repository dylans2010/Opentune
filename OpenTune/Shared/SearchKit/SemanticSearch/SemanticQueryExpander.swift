import Foundation

struct SemanticQueryExpander: Sendable {
    static let maximumQueries = 3
    static let maximumQueryLength = 80
    static let maximumDescriptiveTokens = 5

    func descriptiveTokens(for query: SearchAnalyzedQuery) -> [String] {
        var filterTokens = Set<String>()
        for label in query.genres {
            for phrase in SearchQueryVocabulary.genre(label)?.phrases ?? [] { filterTokens.formUnion(phrase) }
        }
        for label in query.moods {
            for phrase in SearchQueryVocabulary.mood(label)?.phrases ?? [] { filterTokens.formUnion(phrase) }
        }
        let latestYear = Calendar(identifier: .gregorian).component(.year, from: Date()) + 1
        var result: [String] = []
        for token in query.contentTokens where result.count < Self.maximumDescriptiveTokens {
            guard token.count >= 2 || token.unicodeScalars.contains(where: { $0.value > 0x024F }) else { continue }
            guard !SearchQueryVocabulary.functionWords.contains(token),
                  !SearchQueryVocabulary.musicNouns.contains(token),
                  !SearchQueryVocabulary.similarityLeadWords.contains(token),
                  !filterTokens.contains(token),
                  !result.contains(token) else { continue }
            if query.yearRange != nil {
                guard !SearchQueryVocabulary.decadeModifiers.contains(token),
                      SearchQueryVocabulary.decadeStart(for: token) == nil,
                      SearchQueryVocabulary.year(for: token, latest: latestYear) == nil else { continue }
            }
            result.append(token)
        }
        return result
    }

    func remoteQueries(for query: SearchAnalyzedQuery, intent: SearchIntent) -> [String] {
        var queries: [String] = []
        var seen = Set<String>()

        func add(_ words: [String]) {
            guard queries.count < Self.maximumQueries else { return }
            let text = SearchText.collapseWhitespace(words.filter { !$0.isEmpty }.joined(separator: " "))
            let key = SearchText.normalizedKey(text)
            guard !key.isEmpty, text.count <= Self.maximumQueryLength, seen.insert(key).inserted else { return }
            queries.append(text)
        }

        add([query.contentText.isEmpty ? query.normalized : query.contentText])
        let noun = noun(for: intent.listKind ?? query.typeHint)
        if let seed = query.similarToText, !seed.isEmpty {
            add([noun, "similar to", seed])
            return queries
        }
        guard query.hasDescriptiveFilters else { return queries }
        let descriptors = query.moods + query.genres + descriptiveTokens(for: query)
            + [query.yearRange.map(SearchQueryVocabulary.periodLabel) ?? ""]
        add(descriptors + [noun])
        if intent.listKind == nil, query.typeHint == nil, !(query.moods.isEmpty && query.genres.isEmpty) {
            add(descriptors + ["playlist"])
        }
        return queries
    }

    private func noun(for kind: SearchEntityKind?) -> String {
        switch kind {
        case .album: return "albums"
        case .artist: return "artists"
        case .playlist: return "playlists"
        case .song, .radioStation, .none: return "songs"
        case .musicMetadata: return "music"
        }
    }
}
