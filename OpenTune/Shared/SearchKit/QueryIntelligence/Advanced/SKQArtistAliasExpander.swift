import Foundation

/// Expands an artist name into the spellings a listener may type: articles
/// dropped, "&" and "and" swapped, punctuation removed.
struct SKQArtistAliasExpander: Sendable {
    private static let leadingArticles: Set<String> = ["the", "a", "an", "los", "las", "les", "die", "der"]

    /// Every variant worth trying for one name, original first.
    func variants(of name: String) -> [String] {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var values: [String] = [trimmed]
        let words = trimmed.split(whereSeparator: { $0 == " " }).map(String.init)
        if let first = words.first, Self.leadingArticles.contains(first.lowercased()), words.count > 1 {
            values.append(words.dropFirst().joined(separator: " "))
        }
        let ampersand = trimmed.replacingOccurrences(of: "&", with: "and")
        if ampersand != trimmed { values.append(ampersand) }
        let andForm = trimmed.replacingOccurrences(of: " and ", with: " & ", options: .caseInsensitive)
        if andForm != trimmed { values.append(andForm) }
        let punctuationFree = trimmed
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "-", with: " ")
        if punctuationFree != trimmed { values.append(punctuationFree) }
        let compact = punctuationFree.replacingOccurrences(of: " ", with: "")
        if compact != punctuationFree, compact.count > 3 { values.append(compact) }
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// True when two names are the same artist under different spellings.
    func matches(_ first: String, _ second: String) -> Bool {
        let left = Set(variants(of: first).map { $0.lowercased() })
        let right = Set(variants(of: second).map { $0.lowercased() })
        return !left.isDisjoint(with: right)
    }
}
