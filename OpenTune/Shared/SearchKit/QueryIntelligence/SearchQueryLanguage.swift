import Foundation
import NaturalLanguage

/// The dominant writing system a query is written in.
enum SearchScriptFamily: String, Hashable, Sendable, CaseIterable {
    case latin
    case cyrillic
    case arabic
    case hebrew
    case greek
    case han
    case hiragana
    case katakana
    case hangul
    case thai
    case devanagari

    /// Whether a Unicode scalar belongs to this script's primary range.
    func contains(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        switch self {
        case .latin:
            return (0x0041...0x007A).contains(value)
                || (0x00C0...0x024F).contains(value)
                || (0x1E00...0x1EFF).contains(value)
        case .cyrillic:
            return (0x0400...0x052F).contains(value) || (0x2DE0...0x2DFF).contains(value)
        case .arabic:
            return (0x0600...0x06FF).contains(value) || (0x0750...0x077F).contains(value)
                || (0x08A0...0x08FF).contains(value)
        case .hebrew:
            return (0x0590...0x05FF).contains(value)
        case .greek:
            return (0x0370...0x03FF).contains(value) || (0x1F00...0x1FFF).contains(value)
        case .han:
            return (0x4E00...0x9FFF).contains(value) || (0x3400...0x4DBF).contains(value)
        case .hiragana:
            return (0x3040...0x309F).contains(value)
        case .katakana:
            return (0x30A0...0x30FF).contains(value) || (0x31F0...0x31FF).contains(value)
                || (0xFF66...0xFF9D).contains(value)
        case .hangul:
            return (0xAC00...0xD7AF).contains(value) || (0x1100...0x11FF).contains(value)
                || (0x3130...0x318F).contains(value)
        case .thai:
            return (0x0E00...0x0E7F).contains(value)
        case .devanagari:
            return (0x0900...0x097F).contains(value)
        }
    }
}

/// The script and language profile computed for a single query string.
struct SearchQueryLanguageProfile: Hashable, Sendable {
    /// Dominant writing system, or nil when the query has no letters.
    var dominantScript: SearchScriptFamily?
    /// Scripts covering at least ~10% of the letters, most frequent first.
    var significantScripts: [SearchScriptFamily]
    /// NaturalLanguage language code when recognition is confident.
    var languageCode: String?
    /// Recognizer confidence in 0...1.
    var languageConfidence: Double
    /// More than one significant script (e.g. Han + Hiragana, Latin + Hangul).
    var isMixedScript: Bool
    /// Dominant script is non-Latin, so transliteration may help matching.
    var needsTransliteration: Bool
    /// Latin transliteration when it differs from the normalized input.
    var latinized: String?
}

/// Profiles the writing system and language of a raw query string.
struct SearchLanguageProfiler: Sendable {
    private static let minimumSignificantShare = 0.1
    private static let minimumLetters = 3
    private static let minimumConfidence = 0.55

    init() {}

    func profile(of raw: String) -> SearchQueryLanguageProfile {
        var counts: [SearchScriptFamily: Int] = [:]
        var letterCount = 0
        for scalar in raw.unicodeScalars where scalar.properties.isAlphabetic {
            letterCount += 1
            for family in SearchScriptFamily.allCases where family.contains(scalar) {
                counts[family, default: 0] += 1
                break
            }
        }
        let significant = counts
            .filter { Double($0.value) >= Double(max(1, letterCount)) * Self.minimumSignificantShare }
            .sorted { $0.value > $1.value }
            .map(\.key)
        let dominant = significant.first

        var languageCode: String?
        var confidence = 0.0
        if letterCount >= Self.minimumLetters {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(raw)
            if let best = recognizer.languageHypotheses(withMaximum: 1).first {
                confidence = best.value
                if best.key != .undetermined, best.value >= Self.minimumConfidence {
                    languageCode = best.key.rawValue
                }
            }
        }

        return SearchQueryLanguageProfile(
            dominantScript: dominant,
            significantScripts: significant,
            languageCode: languageCode,
            languageConfidence: confidence,
            isMixedScript: significant.count > 1,
            needsTransliteration: dominant != nil && dominant != .latin,
            latinized: SearchText.latinized(raw)
        )
    }
}
