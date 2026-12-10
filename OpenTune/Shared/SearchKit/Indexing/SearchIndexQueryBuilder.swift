import Foundation

struct SearchIndexQueryPlan: Sendable {
    static let tokenLimit = 8
    static let fallbackTokenLimit = 6

    var primaryText: String
    var nameForms: [String]
    var exactForms: [String]
    var compactForms: [String]
    var tokens: [String]
    var alternateTokenSets: [[String]]
    var kindMask: Int64
    var flagMask: Int64
    var limit: Int
    var isScopedListing: Bool

    init(query: SearchAnalyzedQuery, kinds: Set<SearchEntityKind>?, scope: SearchScopeHint, limit: Int) {
        let primary = query.contentText.isEmpty ? query.normalized : query.contentText
        let collapsed = SearchText.collapsingRepeats(primary)
        primaryText = primary
        nameForms = Self.unique([query.normalized, query.contentText])
        exactForms = Self.unique([query.normalized, query.contentText, query.latinized ?? "", collapsed])
        compactForms = Self.unique([query.compact, primary.filter { $0 != " " }])
        isScopedListing = query.contentTokens.isEmpty && scope != .everything
        let baseTokens = query.contentTokens.isEmpty ? (scope == .everything ? query.tokens : []) : query.contentTokens
        tokens = Array(baseTokens.prefix(Self.tokenLimit))
        var alternates: [[String]] = []
        for form in [query.latinized ?? "", collapsed] where !form.isEmpty && form != primary {
            let set = Array(SearchText.tokens(ofNormalized: form).prefix(Self.tokenLimit))
            if !set.isEmpty, set != tokens, !alternates.contains(set) { alternates.append(set) }
        }
        alternateTokenSets = alternates
        kindMask = SearchEntityKind.indexMask(kinds)
        flagMask = SearchIndexFlags.scope(scope).rawValue
        self.limit = max(0, limit)
    }

    var fuzzyTokens: [String] {
        tokens.isEmpty ? SearchText.tokens(ofNormalized: primaryText) : tokens
    }

    private static func unique(_ values: [String]) -> [String] {
        var result: [String] = []
        for value in values where !value.isEmpty && !result.contains(value) {
            result.append(value)
        }
        return result
    }
}

struct SearchIndexRow {
    var id: Int64
    var flags: SearchIndexFlags
    var playCount: Int
    var lastPlayed: Date?
    var normTitle: String
    var normArtist: String
    var payload: Data

    init(_ row: SearchDatabaseRow) {
        id = row.integer(0)
        flags = SearchIndexFlags(rawValue: row.integer(1))
        playCount = row.int(2)
        lastPlayed = row.date(3)
        normTitle = row.text(4)
        normArtist = row.text(5)
        payload = row.blob(6)
    }

    func entity(using decoder: JSONDecoder) -> SearchEntity? {
        try? decoder.decode(SearchEntity.self, from: payload)
    }

    func candidate(using decoder: JSONDecoder) -> SearchCandidate? {
        entity(using: decoder).map { flags.candidate(for: $0, playCount: playCount, lastPlayed: lastPlayed) }
    }
}

struct SearchIndexRowCollector {
    private(set) var rows: [SearchIndexRow] = []
    private var seen = Set<Int64>()
    let limit: Int

    init(limit: Int) {
        self.limit = limit
    }

    var count: Int { rows.count }
    var isFull: Bool { rows.count >= limit }
    var remaining: Int { max(0, limit - rows.count) }

    mutating func append(_ candidates: [SearchIndexRow]) {
        for row in candidates where !isFull && seen.insert(row.id).inserted {
            rows.append(row)
        }
    }
}

enum SearchIndexQueryBuilder {
    static let trigramSlots = 24
    static let phoneticSlots = 8

    static let columns = "e.id, e.flags, e.play_count, e.last_played, e.norm_title, e.norm_artist, e.payload"
    private static let filters = "((?2 >> e.kind) & 1) = 1 AND (e.flags & ?3) = ?3"
    private static let personalOrder = "(e.flags & 1) DESC, e.play_count DESC, e.source_rank ASC"

    static let exactTitle = "SELECT \(columns) FROM entity e WHERE e.norm_title = ?1 AND \(filters) ORDER BY \(personalOrder) LIMIT ?4"
    static let exactCompact = "SELECT \(columns) FROM entity e WHERE e.compact_title = ?1 AND \(filters) ORDER BY \(personalOrder) LIMIT ?4"
    static let exactArtist = "SELECT \(columns) FROM entity e WHERE e.norm_artist = ?1 AND \(filters) ORDER BY \(personalOrder) LIMIT ?4"

    static let fullText = """
        SELECT \(columns) FROM entity_fts JOIN entity e ON e.id = entity_fts.rowid \
        WHERE entity_fts MATCH ?1 AND \(filters) \
        ORDER BY bm25(entity_fts, 10.0, 6.0, 3.0, 1.0) * (1.0 + 0.25 * ((e.flags & 1) != 0) + MIN(e.play_count, 50) * 0.01) LIMIT ?4
        """

    static let scopedListing = """
        SELECT \(columns) FROM entity e WHERE ((?1 >> e.kind) & 1) = 1 AND (e.flags & ?2) = ?2 \
        ORDER BY e.last_played DESC, e.play_count DESC, e.source_rank ASC LIMIT ?3
        """

    static let titlePrefix = """
        SELECT \(columns) FROM entity e WHERE e.norm_title >= ?1 AND e.norm_title < ?2 \
        ORDER BY \(personalOrder) LIMIT ?3
        """

    static let artistPrefix = """
        SELECT a.name, MIN(a.display), MAX(e.flags & 1), SUM(e.play_count) FROM artist_name a \
        JOIN entity e ON e.id = a.entity_rowid WHERE a.name >= ?1 AND a.name < ?2 \
        GROUP BY a.name ORDER BY 3 DESC, 4 DESC LIMIT ?3
        """

    static let titleFullText = """
        SELECT \(columns) FROM entity_fts JOIN entity e ON e.id = entity_fts.rowid \
        WHERE entity_fts MATCH ?1 ORDER BY \(personalOrder) LIMIT ?2
        """

    static let kindsWithTitle = "SELECT DISTINCT kind FROM entity WHERE norm_title = ?1 AND (kind != 3 OR (flags & 1) != 0)"
    static let kindsWithCompactTitle = "SELECT DISTINCT kind FROM entity WHERE compact_title = ?1 AND (kind != 3 OR (flags & 1) != 0)"
    static let artistNameExists = "SELECT 1 FROM artist_name WHERE name = ?1 LIMIT 1"

    static let trigramCandidates: String = {
        let placeholders = (0..<trigramSlots).map { "?\($0 + 5)" }.joined(separator: ", ")
        return """
            SELECT \(columns) FROM (\
            SELECT entity_rowid, COUNT(*) AS hits FROM trigram \
            JOIN entity scoped_entity ON scoped_entity.id = trigram.entity_rowid \
            WHERE gram IN (\(placeholders)) AND ((?2 >> scoped_entity.kind) & 1) = 1 AND (scoped_entity.flags & ?3) = ?3 \
            GROUP BY entity_rowid HAVING hits >= ?1 ORDER BY hits DESC LIMIT ?4) t \
            JOIN entity e ON e.id = t.entity_rowid WHERE \(filters) ORDER BY t.hits DESC, \(personalOrder)
            """
    }()

    static let phoneticCandidates: String = {
        let placeholders = (0..<phoneticSlots).map { "?\($0 + 5)" }.joined(separator: ", ")
        return """
            SELECT \(columns) FROM (\
            SELECT entity_rowid, COUNT(*) AS hits FROM phonetic_token \
            JOIN entity scoped_entity ON scoped_entity.id = phonetic_token.entity_rowid \
            WHERE token IN (\(placeholders)) AND ((?2 >> scoped_entity.kind) & 1) = 1 AND (scoped_entity.flags & ?3) = ?3 \
            GROUP BY entity_rowid ORDER BY hits DESC LIMIT ?4) p \
            JOIN entity e ON e.id = p.entity_rowid WHERE \(filters) ORDER BY p.hits DESC, \(personalOrder)
            """
    }()

    static func tokenTable(tokenCount: Int, matchingAll: Bool) -> String {
        let probe = "SELECT entity_rowid FROM entity_token WHERE token >= ? AND token < ?"
        let combined = Array(repeating: probe, count: tokenCount).joined(separator: matchingAll ? " INTERSECT " : " UNION ")
        return """
            SELECT \(columns) FROM entity e WHERE e.id IN (\(combined)) \
            AND ((? >> e.kind) & 1) = 1 AND (e.flags & ?) = ? ORDER BY \(personalOrder) LIMIT ?
            """
    }

    static func quoted(_ token: String) -> String {
        "\"" + token.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func prefixMatch(_ tokens: [String], matchingAll: Bool) -> String {
        tokens.map { quoted($0) + "*" }.joined(separator: matchingAll ? " AND " : " OR ")
    }

    static func titlePrefixMatch(_ tokens: [String]) -> String {
        "norm_title : (" + prefixMatch(tokens, matchingAll: true) + ")"
    }

    static func phraseMatch(_ phrases: [String]) -> String {
        phrases.map(quoted).joined(separator: " AND ")
    }

    static func upperBound(forPrefix prefix: String) -> String {
        prefix + "\u{10FFFF}"
    }

    static func likePattern(containing text: String) -> String {
        var escaped = ""
        for character in text {
            if character == "%" || character == "_" || character == "\\" { escaped.append("\\") }
            escaped.append(character)
        }
        return "%" + escaped + "%"
    }
}
