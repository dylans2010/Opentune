import Foundation

struct SearchQueryEntityParts: Hashable, Sendable {
    var leading: String
    var trailing: String
    var isOrdered: Bool
}

struct SearchQueryParser {
    static let maximumStructuredTokens = 24

    enum TokenClass {
        case genre
        case mood
        case period
        case weakYear
        case noun
        case function
        case other
    }

    let trimmed: String
    let exactKey: String
    let normalized: String
    let tokens: [String]
    let latestYear: Int

    var removed: [Bool]
    var locked: [Bool]
    var quotedPhrases: [String] = []
    var scope: SearchScopeHint = .everything
    var typeHint: SearchEntityKind?
    var wantsLyrics = false
    var similarToText: String?
    var hasExplicitSimilarity = false
    var featuredArtists: [String] = []
    var connectorIndex: Int?
    var dashBoundary: Int?
    var hasRemovedLeadingWord = false
    var typeWordIndex: Int?
    var yearRange: ClosedRange<Int>?
    var genres: [String] = []
    var moods: [String] = []
    var isNaturalLanguage = false
    var wasRestored = false

    init(_ raw: String) {
        trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        exactKey = SearchText.exactKey(trimmed)
        normalized = SearchText.normalizedKey(trimmed)
        tokens = SearchText.tokens(ofNormalized: normalized)
        latestYear = Calendar(identifier: .gregorian).component(.year, from: Date()) + 1
        removed = [Bool](repeating: false, count: tokens.count)
        locked = [Bool](repeating: false, count: tokens.count)
        lockQuotedPhrases()
        guard !tokens.isEmpty, tokens.count <= Self.maximumStructuredTokens else { return }
        recognizeScope()
        recognizeSimilarity()
        recognizeLyrics()
        recognizeTypeWords()
        recognizeFeaturedArtists()
        recognizeConnector()
        recognizeFilters()
        restoreIfEmpty()
    }

    var contentTokens: [String] {
        tokens.indices.filter { !removed[$0] }.map { tokens[$0] }
    }

    var entityParts: SearchQueryEntityParts? {
        guard !wasRestored else { return nil }
        let boundary: Int
        let isOrdered: Bool
        if let connectorIndex {
            boundary = connectorIndex
            isOrdered = true
        } else if let dashBoundary {
            boundary = dashBoundary
            isOrdered = false
        } else {
            return nil
        }
        let leading = tokens.indices.filter { $0 < boundary && !removed[$0] }.map { tokens[$0] }
        let trailing = tokens.indices.filter { $0 >= boundary && !removed[$0] }.map { tokens[$0] }
        guard !trailing.isEmpty, isOrdered || !leading.isEmpty else { return nil }
        return SearchQueryEntityParts(
            leading: leading.joined(separator: " "), trailing: trailing.joined(separator: " "), isOrdered: isOrdered
        )
    }

    func isFree(_ index: Int) -> Bool {
        tokens.indices.contains(index) && !removed[index] && !locked[index]
    }

    var freeIndices: [Int] { tokens.indices.filter { isFree($0) } }

    func matches(_ phrase: [String], at index: Int) -> Bool {
        guard index >= 0, index + phrase.count <= tokens.count else { return false }
        for offset in phrase.indices where tokens[index + offset] != phrase[offset] || !isFree(index + offset) {
            return false
        }
        return true
    }

    mutating func remove(_ range: Range<Int>) {
        for index in range where tokens.indices.contains(index) { removed[index] = true }
    }

    private mutating func lockQuotedPhrases() {
        let segments = exactKey.split(separator: "\"", omittingEmptySubsequences: false)
        guard segments.count >= 3 else { return }
        var searchStart = 0
        for (position, segment) in segments.enumerated() where position % 2 == 1 && position < segments.count - 1 {
            let phraseTokens = SearchText.tokens(String(segment))
            guard !phraseTokens.isEmpty else { continue }
            let phrase = phraseTokens.joined(separator: " ")
            if !quotedPhrases.contains(phrase) { quotedPhrases.append(phrase) }
            guard phraseTokens.count <= tokens.count, searchStart <= tokens.count - phraseTokens.count else { continue }
            for start in searchStart...(tokens.count - phraseTokens.count)
            where Array(tokens[start..<(start + phraseTokens.count)]) == phraseTokens {
                for index in start..<(start + phraseTokens.count) { locked[index] = true }
                searchStart = start + phraseTokens.count
                break
            }
        }
    }

    private mutating func recognizeScope() {
        for entry in SearchQueryVocabulary.scopePhrases {
            let length = entry.tokens.count
            guard length <= tokens.count else { continue }
            for start in 0...(tokens.count - length) where matches(entry.tokens, at: start) {
                if length == 1 {
                    let free = freeIndices
                    guard tokens.count > 1, start == free.first || start == free.last else { continue }
                }
                remove(start..<(start + length))
                scope = entry.scope
                if start == 0 { hasRemovedLeadingWord = true }
                return
            }
        }
    }

    private mutating func recognizeSimilarity() {
        for marker in SearchQueryVocabulary.similarityMarkers {
            guard marker.count < tokens.count else { continue }
            for start in 0...(tokens.count - marker.count) where matches(marker, at: start) {
                let lead = freeIndices.filter { $0 < start }
                let subject = (start + marker.count..<tokens.count).filter { !removed[$0] }
                guard !subject.isEmpty else { continue }
                let lockedLead = (0..<start).contains { locked[$0] && !removed[$0] }
                guard !lockedLead, lead.allSatisfy({ SearchQueryVocabulary.similarityLeadWords.contains(tokens[$0]) }) else { continue }
                let text = subject.map { tokens[$0] }.joined(separator: " ")
                if marker.count == 1, lead.isEmpty {
                    guard scope == .everything else { continue }
                    similarToText = text
                    return
                }
                for index in lead {
                    if typeHint == nil,
                       let kind = SearchQueryVocabulary.hardTypeWords[tokens[index]] ?? SearchQueryVocabulary.singularTypeWords[tokens[index]],
                       kind != .radioStation {
                        typeHint = kind
                    }
                    removed[index] = true
                }
                remove(start..<(start + marker.count))
                similarToText = text
                hasExplicitSimilarity = true
                hasRemovedLeadingWord = true
                return
            }
        }
    }

    private mutating func recognizeLyrics() {
        let free = freeIndices
        guard free.count > 1, let first = free.first, let last = free.last else { return }
        if SearchQueryVocabulary.lyricsWords.contains(tokens[last]) {
            removed[last] = true
            wantsLyrics = true
            return
        }
        guard SearchQueryVocabulary.lyricsWords.contains(tokens[first]) else { return }
        removed[first] = true
        wantsLyrics = true
        hasRemovedLeadingWord = true
        if free.count > 2, SearchQueryVocabulary.lyricsLinkWords.contains(tokens[free[1]]) {
            removed[free[1]] = true
        }
    }

    private mutating func recognizeTypeWords() {
        guard typeHint == nil else { return }
        let free = freeIndices
        guard let first = free.first, let last = free.last, free.count > 1 || scope != .everything else { return }
        let others = free.dropLast()
        let meaningful = others.filter { !SearchQueryVocabulary.functionWords.contains(tokens[$0]) }
        let precedingIsDeterminer = others.last.map { SearchQueryVocabulary.determiners.contains(tokens[$0]) } ?? false
        let word = tokens[last]
        if !precedingIsDeterminer {
            if let kind = SearchQueryVocabulary.hardTypeWords[word], !meaningful.isEmpty || scope != .everything {
                removed[last] = true
                typeWordIndex = last
                typeHint = kind
                return
            }
            if let kind = SearchQueryVocabulary.singularTypeWords[word] {
                let isInverted = SearchQueryVocabulary.invertedTypeWords.contains(word)
                let removesWord = isInverted ? meaningful.count == 1 : meaningful.count >= 2
                if scope != .everything || wantsLyrics || removesWord {
                    removed[last] = true
                    typeWordIndex = last
                    typeHint = kind
                    return
                }
                if !meaningful.isEmpty {
                    typeHint = kind
                    return
                }
            }
        }
        guard free.count > 2, tokens[free[1]] == SearchQueryVocabulary.connector else { return }
        let leadingWord = tokens[first]
        guard let kind = SearchQueryVocabulary.hardTypeWords[leadingWord] ?? SearchQueryVocabulary.singularTypeWords[leadingWord],
              kind != .radioStation else { return }
        removed[first] = true
        typeHint = kind
        hasRemovedLeadingWord = true
    }

    private mutating func recognizeFeaturedArtists() {
        let free = freeIndices
        guard free.count >= 3 else { return }
        for (position, index) in free.enumerated() where position > 0 && position < free.count - 1 {
            let word = tokens[index]
            let following = free[(position + 1)...].map { tokens[$0] }
            if SearchQueryVocabulary.featureMarkers.contains(word) {
                removed[index] = true
                appendFeatured(following)
                return
            }
            if word == SearchQueryVocabulary.softFeatureMarker, following.count <= 3,
               !following.contains(where: { SearchQueryVocabulary.functionWords.contains($0) || SearchQueryVocabulary.pronouns.contains($0) }) {
                appendFeatured(following)
                return
            }
        }
    }

    private mutating func appendFeatured(_ words: [String]) {
        var names = [words.joined(separator: " ")]
        var current: [String] = []
        var pieces: [String] = []
        for word in words {
            if SearchQueryVocabulary.nameJoiners.contains(word) {
                if !current.isEmpty { pieces.append(current.joined(separator: " ")) }
                current = []
            } else {
                current.append(word)
            }
        }
        if !current.isEmpty { pieces.append(current.joined(separator: " ")) }
        if pieces.count > 1 { names.append(contentsOf: pieces) }
        for name in names where !name.isEmpty && !featuredArtists.contains(name) && featuredArtists.count < 4 {
            featuredArtists.append(name)
        }
    }

    private mutating func recognizeConnector() {
        let free = freeIndices
        for (position, index) in free.enumerated() where tokens[index] == SearchQueryVocabulary.connector {
            guard position < free.count - 1 else { continue }
            let next = tokens[free[position + 1]]
            guard !SearchQueryVocabulary.pronouns.contains(next) else { continue }
            if position == 0 {
                guard hasRemovedLeadingWord else { continue }
            } else if tokens[free[position - 1]] == next {
                continue
            }
            removed[index] = true
            connectorIndex = index
            return
        }
        for separator in SearchQueryVocabulary.dashSeparators {
            guard let range = trimmed.range(of: separator) else { continue }
            let leading = SearchText.tokens(String(trimmed[..<range.lowerBound]))
            let trailing = SearchText.tokens(String(trimmed[range.upperBound...]))
            guard !leading.isEmpty, !trailing.isEmpty, leading + trailing == tokens else { continue }
            let isYearRange = leading.count == 1 && trailing.count == 1
                && SearchQueryVocabulary.year(for: leading[0], latest: latestYear) != nil
                && SearchQueryVocabulary.year(for: trailing[0], latest: latestYear) != nil
            let lastLeading = leading.count - 1
            let endsWithYearRange = SearchQueryVocabulary.year(for: leading[lastLeading], latest: latestYear) != nil
                && SearchQueryVocabulary.year(for: trailing[0], latest: latestYear) != nil
            guard !isYearRange, !endsWithYearRange else { continue }
            dashBoundary = leading.count
            return
        }
    }

    private mutating func restoreIfEmpty() {
        guard scope == .everything, !tokens.isEmpty, !removed.contains(false) else { return }
        removed = [Bool](repeating: false, count: tokens.count)
        wasRestored = true
    }
}
