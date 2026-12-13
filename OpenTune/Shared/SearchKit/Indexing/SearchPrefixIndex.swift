import Foundation

/// Sorted-token prefix index over the title, artist, album and genre tokens of
/// a record set. Lookups binary-search the token table so prefix resolution
/// stays cheap even for large libraries; results are bounded.
struct SearchPrefixIndex: Sendable {
    struct Entry: Sendable, Comparable {
        var token: String
        var record: Int
        var field: SearchIndexedField

        static func < (lhs: Entry, rhs: Entry) -> Bool {
            lhs.token != rhs.token ? lhs.token < rhs.token : lhs.record < rhs.record
        }
    }

    struct Match: Sendable {
        var record: Int
        var field: SearchIndexedField
        var token: String
        /// True when the query equals the whole indexed token.
        var isExactToken: Bool
    }

    static let maximumTokensPerField = 24
    static let maximumDistinctTokens = 200_000

    private var entries: [Entry] = []
    private(set) var recordCount = 0

    var tokenCount: Int { entries.count }
    var isEmpty: Bool { entries.isEmpty }

    init() {}

    init(records: [SearchIndexRecord]) {
        build(records: records)
    }

    mutating func build(records: [SearchIndexRecord]) {
        entries.removeAll(keepingCapacity: true)
        recordCount = records.count
        for (index, record) in records.enumerated() {
            var seen = Set<String>()
            for (field, text) in fields(of: record) {
                for token in SearchText.tokens(ofNormalized: text).prefix(Self.maximumTokensPerField) {
                    let key = token + "\u{1F}" + field.rawValue
                    guard seen.insert(key).inserted else { continue }
                    entries.append(Entry(token: token, record: index, field: field))
                    guard entries.count < Self.maximumDistinctTokens else { break }
                }
            }
        }
        entries.sort()
    }

    mutating func removeAll() {
        entries.removeAll()
        recordCount = 0
    }

    /// Distinct records whose tokens start with the prefix, ordered by field
    /// weight then token then record. `limit` bounds the scan.
    func matches(forPrefix prefix: String, limit: Int) -> [Match] {
        guard limit > 0, !prefix.isEmpty, !entries.isEmpty else { return [] }
        let range = tokenRange(forPrefix: prefix)
        var matches: [Match] = []
        var seen = Set<Int>()
        for entry in entries[range] {
            let key = entry.record * SearchIndexedField.allCases.count + fieldRank(entry.field)
            guard seen.insert(key).inserted else { continue }
            matches.append(Match(record: entry.record, field: entry.field, token: entry.token, isExactToken: entry.token == prefix))
            if matches.count >= limit { break }
        }
        return matches.sorted { lhs, rhs in
            let left = (lhs.isExactToken ? 0 : 1, fieldRank(lhs.field), lhs.token, lhs.record)
            let right = (rhs.isExactToken ? 0 : 1, fieldRank(rhs.field), rhs.token, rhs.record)
            return left < right
        }
    }

    /// Distinct tokens starting with the prefix, shortest first — the raw
    /// material for autocomplete completions.
    func completions(forPrefix prefix: String, limit: Int) -> [String] {
        guard limit > 0, !prefix.isEmpty else { return [] }
        let range = tokenRange(forPrefix: prefix)
        var tokens: [String] = []
        var seen = Set<String>()
        for entry in entries[range] where seen.insert(entry.token).inserted {
            tokens.append(entry.token)
            if tokens.count >= limit * 4 { break }
        }
        return tokens
            .sorted { $0.count != $1.count ? $0.count < $1.count : $0 < $1 }
            .prefix(limit)
            .map { $0 }
    }

    private func fields(of record: SearchIndexRecord) -> [(SearchIndexedField, String)] {
        [
            (.title, record.normTitle),
            (.artist, record.normArtist),
            (.album, record.normAlbum),
            (.genre, record.normGenre),
        ]
    }

    private func fieldRank(_ field: SearchIndexedField) -> Int {
        switch field {
        case .title: return 0
        case .artist: return 1
        case .album: return 2
        case .genre: return 3
        }
    }

    /// Index interval covering every entry whose token starts with `prefix`.
    /// Sorted tokens with a common prefix occupy a contiguous range bounded
    /// by `prefix` and `prefix + \u{10FFFF}`.
    private func tokenRange(forPrefix prefix: String) -> Range<Int> {
        let lower = lowerBound(of: prefix)
        let upper = lowerBound(of: prefix + "\u{10FFFF}")
        return lower..<max(lower, upper)
    }

    private func lowerBound(of key: String) -> Int {
        var lo = 0
        var hi = entries.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if entries[mid].token < key { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
