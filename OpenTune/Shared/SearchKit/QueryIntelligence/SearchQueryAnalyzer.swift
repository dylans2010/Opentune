import Foundation
import NaturalLanguage

struct SearchQueryAnalyzer: Sendable {
    private static let minimumLanguageCharacters = 16
    private static let maximumLanguageCharacters = 400
    private static let minimumLanguageTokens = 4
    private static let minimumLanguageConfidence = 0.6
    private static let minimumNonLatinCharacters = 4

    init() {}

    func analyze(_ raw: String) -> SearchAnalyzedQuery {
        let parser = SearchQueryParser(raw)
        let contentTokens = parser.contentTokens
        return SearchAnalyzedQuery(
            raw: raw,
            trimmed: parser.trimmed,
            exactKey: parser.exactKey,
            normalized: parser.normalized,
            compact: parser.normalized.filter { $0 != " " },
            tokens: parser.tokens,
            quotedPhrases: parser.quotedPhrases,
            contentTokens: contentTokens,
            contentText: contentTokens.joined(separator: " "),
            typeHint: parser.typeHint,
            yearRange: parser.yearRange,
            genres: parser.genres,
            moods: parser.moods,
            featuredArtists: parser.featuredArtists,
            scopeHint: parser.scope,
            wantsLyrics: parser.wantsLyrics,
            similarToText: parser.similarToText,
            isNaturalLanguage: parser.isNaturalLanguage,
            languageCode: languageCode(for: parser),
            latinized: SearchText.latinized(parser.trimmed)
        )
    }

    func entityParts(of query: SearchAnalyzedQuery) -> SearchQueryEntityParts? {
        guard query.tokens.contains(SearchQueryVocabulary.connector)
            || SearchQueryVocabulary.dashSeparators.contains(where: { query.trimmed.contains($0) }) else { return nil }
        return SearchQueryParser(query.raw).entityParts
    }

    private func languageCode(for parser: SearchQueryParser) -> String? {
        let text = parser.trimmed
        let isNonLatin = text.unicodeScalars.contains { $0.value > 0x024F && $0.properties.isAlphabetic }
        let isLongEnough = isNonLatin
            ? text.count >= Self.minimumNonLatinCharacters
            : text.count >= Self.minimumLanguageCharacters && parser.tokens.count >= Self.minimumLanguageTokens
        guard isLongEnough, text.count <= Self.maximumLanguageCharacters else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first,
              best.key != .undetermined, best.value >= Self.minimumLanguageConfidence else { return nil }
        let language = best.key
        return language.rawValue
    }
}
