import Foundation

/// Splits camelCase and PascalCase identifiers into words, and emits the
/// lowercase concatenation so "NowPlaying" matches both "now playing" and
/// "nowplaying".
enum SKUCamelCaseSplitter {
    static func words(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            if index > 0, character.isUppercase {
                let previous = characters[index - 1]
                let next = index + 1 < characters.count ? characters[index + 1] : nil
                let startsWord = previous.isLowercase || previous.isNumber
                    || (previous.isUppercase && next?.isLowercase == true)
                if startsWord, !current.isEmpty {
                    words.append(current)
                    current = ""
                }
            }
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.lowercased() }.filter { !$0.isEmpty }
    }

    static func joined(_ text: String) -> String {
        words(text).joined()
    }

    static func expanded(_ text: String) -> [String] {
        let parts = words(text)
        guard parts.count > 1 else { return parts }
        return parts + [parts.joined()]
    }
}
