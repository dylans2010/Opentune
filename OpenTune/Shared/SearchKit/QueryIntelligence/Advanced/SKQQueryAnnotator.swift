import Foundation

/// One structured read of a query: everything the analysis stage concluded,
/// in a single value that diagnostics can log.
struct SKQQueryAnnotation: Hashable, Sendable {
    var raw: String
    var normalized: String
    var intent: SKQIntent
    var kindHint: SKQKindHint
    var moods: [SKQMood]
    var era: String?
    var languageCode: String?
    var variants: Set<SKQVariantTag>
    var excludedTerms: [String]
    var quotedPhrases: [String]
    var explicitPreference: SKQExplicitPreference
    var complexity: Double
    var tokenCount: Int
    var hasDiacritics: Bool
    var isMixedScript: Bool
}

/// Builds a `SKQQueryAnnotation` from the individual readers, without
/// depending on any of them at compile time beyond this file's own copies.
struct SKQQueryAnnotator: Sendable {
    func annotate(_ raw: String) -> SKQQueryAnnotation {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let strippedEmoji = SKQEmojiStripper().strip(trimmed)
        let brackets = SKQBracketScrubber().scrub(strippedEmoji)
        let normalized = brackets.main.isEmpty ? strippedEmoji : brackets.main
        let tokens = normalized.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        let scripts = Set(normalized.unicodeScalars.compactMap { scalar -> String? in
            guard scalar.properties.isAlphabetic else { return nil }
            return scalar.value < 0x0250 ? "latin" : "other"
        })
        return SKQQueryAnnotation(
            raw: raw,
            normalized: normalized,
            intent: SKQIntentClassifier().classify(normalized),
            kindHint: SKQKindDisambiguator().hint(for: normalized),
            moods: SKQMoodVocabulary().moods(in: normalized),
            era: SKQEraVocabulary().era(in: normalized)?.label,
            languageCode: SKQLanguageHintDetector().languageCode(in: normalized),
            variants: SKQVariantTagger().tag(normalized).tags,
            excludedTerms: SKQNegationTracker().excludedTerms(in: normalized),
            quotedPhrases: SKQQuotedPhraseExtractor().extract(raw).phrases,
            explicitPreference: SKQExplicitIntent().intent(for: normalized).preference,
            complexity: SKQComplexityScore().measure(normalized).score,
            tokenCount: tokens.count,
            hasDiacritics: SKQDiacriticFolder().hasDiacritics(raw),
            isMixedScript: scripts.count > 1
        )
    }
}
