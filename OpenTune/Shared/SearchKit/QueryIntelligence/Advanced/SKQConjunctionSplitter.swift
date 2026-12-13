import Foundation

/// Splits a query on conjunctions into separate search requests: "Daft Punk
/// and Justice" → ["Daft Punk", "Justice"].
struct SKQConjunctionSplitter: Sendable {
    private static let separators = [" and ", " & ", " + ", " vs ", " versus ", ", ", " / "]

    /// One part per request. A single-element result means no conjunction.
    func split(_ text: String) -> [String] {
        var parts: [String] = [text]
        for separator in Self.separators {
            parts = parts.flatMap { part -> [String] in
                guard part.lowercased().contains(separator) else { return [part] }
                let pieces = part.components(separatedBy: separator)
                // A two-word artist name such as "Simon and Garfunkel" should
                // not be split when both sides are a single short word.
                if separator == " and ", pieces.count == 2,
                   pieces.allSatisfy({ $0.split(separator: " ").count == 1 }) {
                    return [part]
                }
                return pieces
            }
        }
        var seen = Set<String>()
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// True when the query yields more than one request.
    func isCompound(_ text: String) -> Bool {
        split(text).count > 1
    }

    /// The largest number of parts this query may split into.
    func partLimit(_ text: String, cap: Int = 4) -> [String] {
        Array(split(text).prefix(cap))
    }
}
