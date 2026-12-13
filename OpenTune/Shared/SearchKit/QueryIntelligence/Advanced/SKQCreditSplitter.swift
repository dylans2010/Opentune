import Foundation

/// Splits a title that carries a feature credit into its base title and the
/// featured names: "Sunflower (feat. Swae Lee)" → title "Sunflower",
/// credits ["Swae Lee"].
struct SKQCreditSplitter: Sendable {
    struct Result: Hashable, Sendable {
        var title: String
        var credits: [String]
    }

    private static let markers: [String] = ["feat.", "feat", "ft.", "ft", "featuring", "with"]
    private static let separators: [String] = ["&", ",", "/", " x ", " and "]

    func split(_ text: String) -> Result {
        let bracket = SKQBracketScrubber().scrub(text)
        if let aside = bracket.asides.first(where: { isCredit(aside: $0) }) {
            let names = names(in: aside)
            if !names.isEmpty {
                return Result(title: bracket.main.isEmpty ? text : bracket.main, credits: names)
            }
        }
        for marker in Self.markers {
            guard let range = text.range(of: "\(marker) ", options: [.backwards, .caseInsensitive]) else { continue }
            let head = String(text[text.startIndex..<range.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "([-")))
            let tail = String(text[range.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ")]")))
            let names = self.names(in: tail)
            if !head.isEmpty, !names.isEmpty {
                return Result(title: head, credits: names)
            }
        }
        return Result(title: bracket.main.isEmpty ? text : bracket.main, credits: [])
    }

    /// True when an aside reads like a credit rather than a version tag.
    func isCredit(aside: String) -> Bool {
        let lower = aside.lowercased()
        return Self.markers.contains { lower.hasPrefix($0) || lower.hasPrefix("\($0) ") }
    }

    /// Splits a credit string into individual names.
    func names(in creditList: String) -> [String] {
        var working = creditList.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = working.lowercased()
        for marker in Self.markers where lower.hasPrefix(marker) {
            working = String(working.dropFirst(marker.count))
            break
        }
        for separator in Self.separators {
            working = working.replacingOccurrences(of: separator, with: "|")
        }
        var seen = Set<String>()
        return working
            .split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
