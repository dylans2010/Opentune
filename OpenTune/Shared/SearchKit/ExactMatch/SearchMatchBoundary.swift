import Foundation

/// Boundary classification of a normalized query inside a normalized field.
///
/// Where the query lands relative to token boundaries is the strongest
/// cheap signal before fuzzy matching: exact-field equality outranks a
/// prefix, a prefix outranks a mid-field token boundary, which outranks a
/// bare substring.
enum SearchMatchBoundary {
    enum Kind: Int, Sendable {
        case exactField = 0
        case prefix
        case tokenBoundary
        case substring
        case none
    }

    static func classify(query: String, field: String) -> Kind {
        guard !query.isEmpty, !field.isEmpty else { return .none }
        if field == query { return .exactField }
        if field.hasPrefix(query + " ") || field.hasPrefix(query) { return .prefix }
        if field.contains(" " + query) { return .tokenBoundary }
        if field.contains(query) { return .substring }
        return .none
    }

    /// Boundary score scaled by how much of the field the query covers.
    static func score(query: String, field: String) -> Double {
        let coverage = min(1, Double(query.count) / Double(max(field.count, 1)))
        switch classify(query: query, field: field) {
        case .exactField: return 1.0
        case .prefix: return 0.75 + 0.25 * coverage
        case .tokenBoundary: return 0.55 + 0.25 * coverage
        case .substring: return 0.3 * coverage
        case .none: return 0
        }
    }
}
