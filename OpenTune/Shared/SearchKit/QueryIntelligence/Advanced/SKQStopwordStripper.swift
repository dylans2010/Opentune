import Foundation

/// Removes filler words that never help a catalogue match ("the", "a",
/// "please") while keeping words that can be part of a title ("love", "in").
struct SKQStopwordStripper: Sendable {
    private static let stopwords: Set<String> = [
        "a", "an", "the", "of", "for", "please", "pls", "plz", "hey", "ok",
        "okay", "um", "uh", "just", "some", "any", "really", "very", "so",
        "me", "i", "want", "wanna", "need", "find", "show", "give", "get",
        "play", "listen", "to", "can", "you", "could", "would", "song", "songs",
        "track", "tracks", "music", "something", "anything"
    ]

    /// Words kept because they can be genuine title words even though they
    /// read as filler.
    private static let protected: Set<String> = ["in", "on", "at", "is", "it", "and", "or", "with", "no"]

    /// Text without filler words. Falls back to the input when every token is
    /// filler, so a query of "the" still searches.
    func strip(_ text: String) -> String {
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\t" })
        let kept = tokens.filter { token in
            let key = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
            return Self.protected.contains(key) || !Self.stopwords.contains(key)
        }
        let result = kept.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? text : result
    }

    /// True when the token is a filler word.
    func isStopword(_ token: String) -> Bool {
        let key = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
        return Self.stopwords.contains(key) && !Self.protected.contains(key)
    }

    /// Filler words present in the query, for diagnostics.
    func removedWords(from text: String) -> [String] {
        text.split(whereSeparator: { $0 == " " })
            .map(String.init)
            .filter { isStopword($0) }
    }
}
