import Foundation

/// Which part of a result a query word is meant to match.
enum SKQFieldScope: String, Hashable, Sendable, CaseIterable {
    case title
    case artist
    case album
    case lyrics
    case genre
    case any
}

/// A detected field scope plus the term it applies to.
struct SKQScopedTerm: Hashable, Sendable {
    var scope: SKQFieldScope
    var term: String
}

/// Reads field wording that is not operator syntax: "the album X", "by X",
/// "sung in X", "title X".
struct SKQFieldScopeDetector: Sendable {
    private static let albumPrefixes = ["album", "the album", "record", "ep"]
    private static let artistPrefixes = ["by", "artist", "singer", "from"]
    private static let lyricPrefixes = ["lyrics", "lyric", "words", "sings", "sung"]

    /// Terms with their scope, in query order.
    func scopedTerms(in text: String) -> [SKQScopedTerm] {
        var results: [SKQScopedTerm] = []
        let lower = text.lowercased()
        for prefix in Self.lyricPrefixes where lower.contains(prefix) {
            results.append(SKQScopedTerm(scope: .lyrics, term: remainder(after: prefix, in: text)))
        }
        for prefix in Self.albumPrefixes where lower.contains("\(prefix) ") {
            results.append(SKQScopedTerm(scope: .album, term: remainder(after: prefix, in: text)))
        }
        for prefix in Self.artistPrefixes where lower.contains(" \(prefix) ") {
            results.append(SKQScopedTerm(scope: .artist, term: remainder(after: prefix, in: text)))
        }
        return results.filter { !$0.term.isEmpty }
    }

    /// Broadest scope named by the query, or `.any`.
    func dominantScope(in text: String) -> SKQFieldScope {
        let lower = text.lowercased()
        if Self.lyricPrefixes.contains(where: { lower.hasPrefix($0) }) { return .lyrics }
        let words = Set(lower.split(whereSeparator: { !$0.isLetter }).map(String.init))
        if !words.isDisjoint(with: ["album", "ep", "record"]) { return .album }
        if !words.isDisjoint(with: ["artist", "singer", "band"]) { return .artist }
        if !words.isDisjoint(with: ["genre", "style"]) { return .genre }
        if !words.isDisjoint(with: ["title", "song", "track"]) { return .title }
        return .any
    }

    /// Multiplier applied to a candidate score for a field.
    func weight(forScope field: SKQFieldScope, query: String) -> Double {
        let dominant = dominantScope(in: query)
        guard dominant != .any else { return 1 }
        return field == dominant ? 1.15 : 0.95
    }

    private func remainder(after prefix: String, in text: String) -> String {
        guard let range = text.range(of: prefix, options: .caseInsensitive) else { return "" }
        return text[range.upperBound...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ":-"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
