import Foundation

/// A requested ordering.
struct SKQSortRequest: Hashable, Sendable {
    enum Field: String, Hashable, Sendable {
        case relevance, newest, oldest, title, artist, duration, popularity
    }

    var field: Field
    var ascending: Bool
}

/// Parses ordering words — "newest first", "alphabetical", "shortest" — and
/// removes them from the query text.
struct SKQSortRequestParser: Sendable {
    private static let table: [(words: [String], field: SKQSortRequest.Field, ascending: Bool)] = [
        (["newest", "latest", "most recent", "recently added"], .newest, false),
        (["oldest", "earliest"], .oldest, true),
        (["alphabetical", "a to z", "az"], .title, true),
        (["z to a"], .title, false),
        (["shortest", "short"], .duration, true),
        (["longest"], .duration, false),
        (["most popular", "popular", "trending"], .popularity, false),
        (["by title", "by name"], .title, true),
        (["by artist"], .artist, true),
        (["by date"], .newest, false)
    ]

    struct Result: Hashable, Sendable {
        var request: SKQSortRequest?
        var stripped: String
    }

    func parse(_ text: String) -> Result {
        let lower = text.lowercased()
        for entry in Self.table {
            for phrase in entry.words where lower.contains(phrase) {
                var ascending = entry.ascending
                if lower.contains("\(phrase) first") { ascending = entry.ascending }
                if lower.contains("\(phrase) last") || lower.contains("descending") { ascending.toggle() }
                let stripped = lower
                    .replacingOccurrences(of: phrase, with: " ")
                    .replacingOccurrences(of: "first", with: " ")
                    .replacingOccurrences(of: "last", with: " ")
                return Result(
                    request: SKQSortRequest(field: entry.field, ascending: ascending),
                    stripped: Self.tidy(stripped)
                )
            }
        }
        return Result(request: nil, stripped: text)
    }

    /// Applies the request to candidate tuples, stable on input order.
    func sorted<T>(_ items: [T], by request: SKQSortRequest?, key: (T) -> String) -> [T] {
        guard let request else { return items }
        let sorted = items.sorted { first, second in
            key(first).localizedStandardCompare(key(second)) == .orderedAscending
        }
        return request.ascending ? sorted : sorted.reversed()
    }

    private static func tidy(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " }).joined(separator: " ")
    }
}
