import Foundation

/// Separates a query's bracketed asides from its main phrase: the title is
/// what sits outside the brackets, the asides are kept for optional matching.
struct SKQBracketScrubber: Sendable {
    struct Result: Hashable, Sendable {
        /// Text outside every bracket pair.
        var main: String
        /// Contents of each bracket pair, in order, without the brackets.
        var asides: [String]
    }

    private static let pairs: [(open: Character, close: Character)] = [
        ("(", ")"), ("[", "]"), ("{", "}"), ("【", "】"), ("（", "）")
    ]

    func scrub(_ text: String) -> Result {
        var main = ""
        var asides: [String] = []
        var depth = 0
        var buffer = ""
        for character in text {
            if Self.pairs.contains(where: { $0.open == character }) {
                depth += 1
                if depth == 1 { buffer = ""; continue }
            } else if Self.pairs.contains(where: { $0.close == character }) {
                if depth > 0 {
                    depth -= 1
                    if depth == 0 {
                        let aside = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !aside.isEmpty { asides.append(aside) }
                        main.append(" ")
                        continue
                    }
                }
            }
            if depth > 0 {
                buffer.append(character)
            } else {
                main.append(character)
            }
        }
        // An unclosed bracket keeps its text in the aside buffer only.
        let cleaned = main
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return Result(main: cleaned, asides: asides)
    }

    /// Query variants that try the title and each aside separately.
    func variants(of text: String) -> [String] {
        let result = scrub(text)
        var values = [result.main]
        values.append(contentsOf: result.asides)
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
