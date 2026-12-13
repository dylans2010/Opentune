import Foundation

/// Fields of an index record that a query token can land on. Kept as a shared
/// vocabulary so independent index structures agree on field identity.
enum SearchIndexedField: String, Hashable, Sendable, CaseIterable {
    case title
    case artist
    case album
    case genre
}

/// Assigns a relative weight to each indexed field and computes a
/// coverage-weighted score for a record against a set of query tokens.
/// Title hits dominate, then artist, album and genre.
struct SearchFieldWeighting: Sendable {
    var title = 1.0
    var artist = 0.65
    var album = 0.4
    var genre = 0.2
    var fullCoverageBonus = 0.15
    var titleOnlyBonus = 0.1

    static let standard = SearchFieldWeighting()

    func weight(of field: SearchIndexedField) -> Double {
        switch field {
        case .title: return title
        case .artist: return artist
        case .album: return album
        case .genre: return genre
        }
    }

    /// Every field whose normalized text contains the token as a whole word or
    /// a word prefix. A token may land on several fields at once.
    func fields(containing token: String, in record: SearchIndexRecord) -> Set<SearchIndexedField> {
        guard !token.isEmpty else { return [] }
        let inner = " " + token
        var matched = Set<SearchIndexedField>()
        for field in SearchIndexedField.allCases {
            let text = text(of: field, in: record)
            guard !text.isEmpty else { continue }
            if text.hasPrefix(token) || text.contains(inner) {
                matched.insert(field)
            }
        }
        return matched
    }

    func text(of field: SearchIndexedField, in record: SearchIndexRecord) -> String {
        switch field {
        case .title: return record.normTitle
        case .artist: return record.normArtist
        case .album: return record.normAlbum
        case .genre: return record.normGenre
        }
    }

    /// Weighted coverage in [0, ~1.2]: each query token contributes the weight
    /// of the strongest field it lands on. Bonuses reward full token coverage
    /// and queries answered by the title alone.
    func score(record: SearchIndexRecord, queryTokens: [String]) -> Double {
        let tokens = queryTokens.filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return 0 }
        var sum = 0.0
        var titleMatches = 0
        for token in tokens {
            let fields = fields(containing: token, in: record)
            guard let strongest = fields.max(by: { weight(of: $0) < weight(of: $1) }) else { continue }
            sum += weight(of: strongest)
            if strongest == .title { titleMatches += 1 }
        }
        guard sum > 0 else { return 0 }
        var value = sum / Double(tokens.count)
        if titleMatches == tokens.count { value += fullCoverageBonus }
        if value >= 1, titleMatches == tokens.count { value += titleOnlyBonus }
        return value
    }

    /// Per-token best field for diagnostics and explanations.
    func bestFields(for queryTokens: [String], in record: SearchIndexRecord) -> [String: SearchIndexedField] {
        var result: [String: SearchIndexedField] = [:]
        for token in queryTokens where !token.isEmpty {
            let fields = fields(containing: token, in: record)
            result[token] = fields.max(by: { weight(of: $0) < weight(of: $1) })
        }
        return result
    }
}
