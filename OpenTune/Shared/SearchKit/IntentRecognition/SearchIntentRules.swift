import Foundation

struct SearchIntentRules {
    let query: SearchAnalyzedQuery
    let evidence: SearchIntentEvidence
    private let knownArtists: [[String]]
    private let knownArtistKeys: Set<String>

    init(query: SearchAnalyzedQuery, evidence: SearchIntentEvidence) {
        self.query = query
        self.evidence = evidence
        var keys = Set<String>()
        var names: [[String]] = []
        for name in evidence.knownArtistNames {
            let key = SearchText.normalizedKey(name)
            guard key.count >= 2, keys.insert(key).inserted else { continue }
            names.append(SearchText.tokens(ofNormalized: key))
        }
        knownArtistKeys = keys
        knownArtists = names.sorted { $0.count > $1.count }
    }

    func resolve() -> SearchIntent {
        if let intent = scopedIntent() { return intent }
        if query.wantsLyrics { return lyricsIntent() }
        if query.typeHint == .radioStation {
            return make(.radio, target: .radioStation, list: .radioStation, confidence: 0.8)
        }
        if let intent = descriptiveIntent() { return intent }
        if query.typeHint == nil, let intent = exactNameIntent() { return intent }
        if let intent = connectorIntent() { return intent }
        if let intent = typeHintIntent() { return intent }
        if let intent = knownArtistEdgeIntent() { return intent }
        if let intent = filterIntent() { return intent }
        let confidence = query.hasQuotedPhrase ? 0.4 : (query.tokens.count > 1 ? 0.3 : 0.2)
        return make(.general, confidence: confidence)
    }

    private func make(
        _ kind: SearchIntentKind, target: SearchEntityKind? = nil, list: SearchEntityKind? = nil,
        artist: String? = nil, title: String? = nil, confidence: Double,
        isLocalOnly: Bool = false, usesSemanticSearch: Bool = false
    ) -> SearchIntent {
        SearchIntent(
            kind: kind, targetKind: target, listKind: list,
            artistText: artist.flatMap { $0.isEmpty ? nil : $0 }, titleText: title.flatMap { $0.isEmpty ? nil : $0 },
            scope: query.scopeHint, confidence: confidence, isLocalOnly: isLocalOnly, usesSemanticSearch: usesSemanticSearch
        )
    }

    private func isKnownArtist(_ text: String) -> Bool {
        !text.isEmpty && knownArtistKeys.contains(text)
    }

    private func scopedIntent() -> SearchIntent? {
        guard query.scopeHint != .everything else { return nil }
        let content = query.contentText
        return make(
            query.scopeHint == .downloads ? .downloads : .library,
            list: query.typeHint == .radioStation ? nil : query.typeHint,
            artist: isKnownArtist(content) ? content : nil,
            confidence: 0.9, isLocalOnly: true, usesSemanticSearch: query.hasDescriptiveFilters
        )
    }

    private func lyricsIntent() -> SearchIntent {
        if let parts = SearchQueryAnalyzer().entityParts(of: query), parts.isOrdered, !parts.leading.isEmpty {
            return make(.lyrics, list: .song, artist: parts.trailing, title: parts.leading, confidence: 0.9)
        }
        return make(.lyrics, list: .song, title: query.contentText, confidence: 0.85)
    }

    private func descriptiveIntent() -> SearchIntent? {
        if query.isNaturalLanguage {
            if query.similarToText == nil, !evidence.exactNameKinds.isEmpty { return nil }
            var confidence = 0.6
            if query.hasDescriptiveFilters || query.similarToText != nil { confidence += 0.15 }
            if query.tokens.count >= 4 { confidence += 0.1 }
            return make(.naturalLanguage, list: query.typeHint, confidence: confidence, usesSemanticSearch: true)
        }
        guard let similar = query.similarToText, evidence.exactNameKinds.isEmpty, isKnownArtist(similar) else { return nil }
        return make(.naturalLanguage, confidence: 0.6, usesSemanticSearch: true)
    }

    private func exactNameIntent() -> SearchIntent? {
        let kinds = evidence.exactNameKinds
        guard !kinds.isEmpty else { return nil }
        let content = query.contentText
        if kinds.count == 1, let kind = kinds.first {
            return make(
                SearchIntentEngine.intentKind(for: kind), target: kind,
                artist: kind == .artist ? content : nil, title: kind == .artist ? nil : content, confidence: 0.9
            )
        }
        if kinds.contains(.artist), !query.hasDescriptiveFilters {
            return make(.artist, target: .artist, artist: content, confidence: 0.65)
        }
        return make(.general, confidence: 0.5)
    }

    private func connectorIntent() -> SearchIntent? {
        guard let parts = SearchQueryAnalyzer().entityParts(of: query) else { return nil }
        let hint = query.typeHint == .radioStation ? nil : query.typeHint
        if parts.isOrdered {
            let isKnown = isKnownArtist(parts.trailing)
            if parts.leading.isEmpty {
                if let hint, hint != .artist {
                    return make(.combined, list: hint, artist: parts.trailing, confidence: isKnown ? 0.9 : 0.7)
                }
                return make(.artist, target: .artist, list: hint, artist: parts.trailing, confidence: isKnown ? 0.9 : 0.7)
            }
            let target = hint == .artist ? nil : hint
            return make(
                .combined, target: target, list: target, artist: parts.trailing, title: parts.leading,
                confidence: isKnown ? 0.9 : 0.7
            )
        }
        if isKnownArtist(parts.leading) {
            return make(.combined, artist: parts.leading, title: parts.trailing, confidence: 0.85)
        }
        if isKnownArtist(parts.trailing) {
            return make(.combined, artist: parts.trailing, title: parts.leading, confidence: 0.85)
        }
        return make(.combined, artist: parts.leading, title: parts.trailing, confidence: 0.45)
    }

    private func typeHintIntent() -> SearchIntent? {
        guard let hint = query.typeHint, hint != .radioStation, !query.contentTokens.isEmpty else { return nil }
        let full = query.contentText
        var stripped: String?
        if query.contentTokens.count > 1, let last = query.contentTokens.last,
           SearchQueryVocabulary.singularTypeWords[last] == hint {
            stripped = query.contentTokens.dropLast().joined(separator: " ")
        }
        let hasExactArtist = evidence.exactNameKinds.contains(.artist)
        if hint == .artist {
            if let stripped, isKnownArtist(stripped), !hasExactArtist {
                return make(.artist, target: .artist, list: .artist, artist: stripped, confidence: 0.85)
            }
            let isKnown = isKnownArtist(full) || hasExactArtist
            return make(.artist, target: .artist, list: .artist, artist: full, confidence: isKnown ? 0.9 : 0.7)
        }
        if let stripped {
            if isKnownArtist(stripped) {
                return make(.combined, list: hint, artist: stripped, confidence: 0.85)
            }
            let isExact = evidence.exactNameKinds.contains(hint)
            return make(
                SearchIntentEngine.intentKind(for: hint), target: isExact ? hint : nil, list: hint,
                artist: isExact ? nil : stripped, title: full, confidence: isExact ? 0.85 : 0.5
            )
        }
        if isKnownArtist(full) || hasExactArtist {
            return make(.combined, list: hint, artist: full, confidence: 0.9)
        }
        if evidence.exactNameKinds.contains(hint) {
            return make(SearchIntentEngine.intentKind(for: hint), target: hint, list: hint, title: full, confidence: 0.8)
        }
        if let edge = knownArtistEdge() {
            return make(.combined, target: hint, list: hint, artist: edge.artist, title: edge.title, confidence: 0.8)
        }
        if let last = query.tokens.last, SearchQueryVocabulary.singularTypeWords[last] == hint {
            return make(SearchIntentEngine.intentKind(for: hint), list: hint, artist: full, title: full, confidence: 0.5)
        }
        return make(.combined, list: hint, artist: full, confidence: 0.55)
    }

    private func knownArtistEdge() -> (artist: String, title: String, isMultiword: Bool)? {
        let content = query.contentTokens
        guard content.count >= 2 else { return nil }
        for name in knownArtists where name.count < content.count {
            let isPrefix = SearchText.containsTokenSequence(name, in: Array(content.prefix(name.count)))
            let isSuffix = !isPrefix && SearchText.containsTokenSequence(name, in: Array(content.suffix(name.count)))
            guard isPrefix || isSuffix else { continue }
            let remainder = isPrefix ? content.dropFirst(name.count) : content.dropLast(name.count)
            return (name.joined(separator: " "), remainder.joined(separator: " "), name.count > 1)
        }
        return nil
    }

    private func knownArtistEdgeIntent() -> SearchIntent? {
        guard let edge = knownArtistEdge() else { return nil }
        return make(.combined, artist: edge.artist, title: edge.title, confidence: edge.isMultiword ? 0.85 : 0.65)
    }

    private func filterIntent() -> SearchIntent? {
        guard query.hasDescriptiveFilters else { return nil }
        let usesSemanticSearch = evidence.exactNameKinds.isEmpty
        guard query.contentTokens == query.tokens else {
            return make(.general, confidence: 0.5, usesSemanticSearch: usesSemanticSearch)
        }
        let kind: SearchIntentKind
        if !query.genres.isEmpty, query.moods.isEmpty, query.yearRange == nil {
            kind = .genre
        } else if !query.moods.isEmpty, query.genres.isEmpty, query.yearRange == nil {
            kind = .mood
        } else if query.yearRange != nil, query.genres.isEmpty, query.moods.isEmpty {
            kind = .releasePeriod
        } else {
            kind = .general
        }
        return make(kind, confidence: 0.6, usesSemanticSearch: usesSemanticSearch)
    }
}
