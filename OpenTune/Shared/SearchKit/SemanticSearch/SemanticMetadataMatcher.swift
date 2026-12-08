import Foundation

struct SemanticMetadataMatcher: Sendable {
    enum YearPolicy: Sendable {
        case required
        case whenKnown
    }

    struct Texts: Sendable {
        var genre: String
        var title: String
        var album: String
        var context: String

        init(genre: String = " ", title: String = " ", album: String = " ", context: String = " ") {
            self.genre = genre
            self.title = title
            self.album = album
            self.context = context
        }
    }

    private struct Term: Sendable {
        var phrases: [[UInt8]]
        var related: [[UInt8]]
    }

    private let genres: [Term]
    private let moods: [Term]
    private let tokens: [[UInt8]]
    let yearRange: ClosedRange<Int>?

    init(plan: SemanticSearchPlan, descriptiveTokens: [String]) {
        genres = plan.genres.map { label in
            let phrases = SearchQueryVocabulary.genre(label)?.paddedPhrases ?? [Self.padded(label)]
            return Term(phrases: phrases.map { Array($0.utf8) }, related: [])
        }
        moods = plan.moods.map { label in
            let term = SearchQueryVocabulary.mood(label)
            return Term(
                phrases: (term?.paddedPhrases ?? [Self.padded(label)]).map { Array($0.utf8) },
                related: (term?.paddedRelated ?? []).map { Array($0.utf8) }
            )
        }
        tokens = descriptiveTokens.map { Array((" " + $0 + " ").utf8) }
        yearRange = plan.yearRange
    }

    var isEmpty: Bool { genres.isEmpty && moods.isEmpty && tokens.isEmpty && yearRange == nil }
    var hasTextCriteria: Bool { !(genres.isEmpty && moods.isEmpty && tokens.isEmpty) }

    static func padded(_ text: String?) -> String {
        guard let text, !text.isEmpty else { return " " }
        let key = SearchText.normalizedKey(text)
        return key.isEmpty ? " " : " " + key + " "
    }

    static func contains(_ text: String, _ needle: [UInt8]) -> Bool {
        let length = needle.count
        guard length > 0, text.utf8.count >= length else { return false }
        let found = text.utf8.withContiguousStorageIfAvailable { haystack in
            needle.withUnsafeBufferPointer { pattern in
                let first = pattern[0]
                let last = haystack.count - length
                var start = 0
                while start <= last {
                    if haystack[start] == first {
                        var offset = 1
                        while offset < length, haystack[start + offset] == pattern[offset] { offset += 1 }
                        if offset == length { return true }
                    }
                    start += 1
                }
                return false
            }
        }
        if let found { return found }
        return Array(text.utf8).firstRange(of: needle) != nil
    }

    private static func any(_ needles: [[UInt8]], in text: String) -> Bool {
        guard text.utf8.count > 1 else { return false }
        for needle in needles where contains(text, needle) { return true }
        return false
    }

    func touches(_ paddedText: String) -> Bool {
        for term in genres where Self.any(term.phrases, in: paddedText) { return true }
        for term in moods where Self.any(term.phrases, in: paddedText) { return true }
        return Self.any(tokens, in: paddedText)
    }

    func score(_ texts: Texts, releaseYear: Int?, yearPolicy: YearPolicy) -> Double? {
        var total = 0.0
        var dimensions = 0
        var textSupport = 0.0
        var hasYearMatch = false
        if let yearRange {
            if let releaseYear {
                guard yearRange.contains(releaseYear) else { return nil }
                hasYearMatch = true
                total += 1
                dimensions += 1
            } else if yearPolicy == .required {
                return nil
            }
        }
        if !genres.isEmpty {
            var best = 0.0
            for term in genres {
                if Self.any(term.phrases, in: texts.genre) {
                    best = 1
                    break
                }
                if Self.any(term.phrases, in: texts.context) {
                    best = max(best, 0.7)
                } else if best < 0.5, Self.any(term.phrases, in: texts.title) || Self.any(term.phrases, in: texts.album) {
                    best = 0.5
                }
            }
            total += best
            textSupport += best
            dimensions += 1
        }
        if !moods.isEmpty {
            var best = 0.0
            for term in moods {
                if Self.any(term.phrases, in: texts.genre) {
                    best = 0.8
                    break
                }
                if Self.any(term.phrases, in: texts.context) {
                    best = max(best, 0.75)
                } else if best < 0.6, Self.any(term.phrases, in: texts.title) || Self.any(term.phrases, in: texts.album) {
                    best = 0.6
                } else if best < 0.5, Self.any(term.related, in: texts.genre) {
                    best = 0.5
                }
            }
            total += best
            textSupport += best
            dimensions += 1
        }
        if !tokens.isEmpty {
            let matched = tokens.count(where: {
                Self.contains(texts.title, $0) || Self.contains(texts.album, $0) || Self.contains(texts.context, $0)
            })
            let fraction = Double(matched) / Double(tokens.count)
            let value = fraction >= 0.5 ? fraction * 0.6 : 0
            total += value
            textSupport += value
            dimensions += 1
        }
        guard dimensions > 0 else { return nil }
        if hasTextCriteria {
            guard textSupport > 0 else { return nil }
            return min(1, 0.3 + 0.65 * total / Double(dimensions))
        }
        return hasYearMatch ? 0.6 : nil
    }
}
