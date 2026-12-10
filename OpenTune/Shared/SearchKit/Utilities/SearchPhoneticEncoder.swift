import Foundation

enum SearchPhoneticEncoder {
    static func key(for text: String) -> String {
        SearchText.tokens(text)
            .map(tokenKey(for:))
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func tokenKey(for token: String) -> String {
        var letters = SearchText.normalizedKey(token)
            .filter { $0.isLetter }
            .lowercased()
        guard !letters.isEmpty else { return "" }

        for (prefix, replacement) in [
            ("kn", "n"), ("gn", "n"), ("wr", "r"), ("ps", "s"), ("ph", "f"),
        ] where letters.hasPrefix(prefix) {
            letters = replacement + String(letters.dropFirst(prefix.count))
            break
        }
        letters = letters.replacingOccurrences(of: "ph", with: "f")
        letters = letters.replacingOccurrences(of: "ck", with: "k")
        letters = letters.replacingOccurrences(of: "q", with: "k")

        let scalars = Array(letters.unicodeScalars)
        guard let first = scalars.first else { return "" }
        var result = String(first)
        var previousCode = code(first)
        for scalar in scalars.dropFirst() {
            guard let currentCode = code(scalar) else {
                if scalar != "h", scalar != "w" { previousCode = nil }
                continue
            }
            if currentCode != previousCode {
                result.append(currentCode)
                previousCode = currentCode
            }
        }
        return result
    }

    private static func code(_ scalar: Unicode.Scalar) -> Character? {
        switch scalar {
        case "b", "f", "p", "v": return "1"
        case "c", "g", "j", "k", "q", "s", "x", "z": return "2"
        case "d", "t": return "3"
        case "l": return "4"
        case "m", "n": return "5"
        case "r": return "6"
        default: return nil
        }
    }
}
