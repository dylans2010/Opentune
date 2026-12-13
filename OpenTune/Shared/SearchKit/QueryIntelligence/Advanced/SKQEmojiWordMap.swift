import Foundation

/// Maps emoji to the word a listener would type instead, so "🔥" finds "fire"
/// tracks. Only well-known mappings are included; unknown emoji add nothing.
struct SKQEmojiWordMap: Sendable {
    private static let table: [String: String] = [
        "🔥": "fire", "💧": "water", "🌧": "rain", "☀️": "sun", "🌙": "moon",
        "⭐️": "star", "💔": "heartbreak", "❤️": "love", "🖤": "dark",
        "🎉": "party", "🎊": "celebration", "💃": "dance", "🕺": "dance",
        "🎸": "guitar", "🎹": "piano", "🥁": "drums", "🎤": "sing",
        "🎧": "headphones", "💿": "album", "📀": "album", "🎵": "song",
        "🎶": "song", "😢": "sad", "😭": "sad", "😊": "happy", "😎": "cool",
        "🤘": "rock", "✌️": "peace", "🌊": "wave", "🌴": "summer",
        "❄️": "winter", "🎄": "christmas", "👻": "halloween", "🚀": "space"
    ]

    /// The word for an emoji, if known.
    func word(for emoji: String) -> String? {
        Self.table[emoji]
    }

    /// Words for every known emoji in the text, in order.
    func words(in text: String) -> [String] {
        var result: [String] = []
        for character in text {
            let key = String(character)
            if let word = Self.table[key] { result.append(word) }
        }
        return result
    }

    /// Text plus the words for its emoji, so matching can use both.
    func expanded(_ text: String) -> String {
        let extras = words(in: text)
        guard !extras.isEmpty else { return text }
        return ([text] + extras).joined(separator: " ")
    }

    /// Number of known emoji in the text.
    func matchCount(in text: String) -> Int {
        words(in: text).count
    }
}
