import Foundation

/// In-memory trigram inverted index used to accelerate substring lookups.
/// Each record contributes the unique trigrams of its normalized fields;
/// queries count shared grams per record to rank substring candidates.
struct SearchNGramIndex: Sendable {
    struct Posting: Hashable, Sendable {
        var record: Int
        var field: SearchIndexedField
    }

    struct Hit: Sendable {
        var record: Int
        var fields: Set<SearchIndexedField>
        var sharedGrams: Int
        /// Fraction of the query grams found on this record, in (0, 1].
        var coverage: Double
    }

    static let maximumPostingsPerGram = 8_000
    static let minimumCoverage = 0.34

    private var postings: [String: Set<Posting>] = [:]
    private var gramsByRecord: [Int: [String: Set<SearchIndexedField>]] = [:]

    private(set) var recordCount = 0
    var indexedGramCount: Int { postings.count }
    var isEmpty: Bool { recordCount == 0 }

    init() {}

    init(records: [SearchIndexRecord]) {
        for (index, record) in records.enumerated() {
            insert(record: index, normTitle: record.normTitle, normArtist: record.normArtist, normAlbum: record.normAlbum)
        }
    }

    /// Indexes one record. `record` is a caller-owned dense row identifier
    /// (array offset, rowid, …) reused verbatim in returned hits.
    mutating func insert(record: Int, normTitle: String, normArtist: String, normAlbum: String) {
        guard record >= 0 else { return }
        var owned: [String: Set<SearchIndexedField>] = [:]
        func absorb(_ text: String, _ field: SearchIndexedField) {
            guard !text.isEmpty else { return }
            for gram in SearchEditDistance.trigrams(text) {
                guard owned[gram]?.contains(field) != true else { continue }
                owned[gram, default: []].insert(field)
                add(gram, record: record, field: field)
            }
        }
        absorb(normTitle, .title)
        if normArtist != normTitle { absorb(normArtist, .artist) }
        absorb(normAlbum, .album)
        gramsByRecord[record] = owned
        recordCount = max(recordCount, record + 1)
    }

    /// Removes every posting contributed by the record, if it was indexed.
    mutating func remove(record: Int) {
        guard let owned = gramsByRecord.removeValue(forKey: record) else { return }
        for (gram, fields) in owned {
            for field in fields {
                postings[gram]?.remove(Posting(record: record, field: field))
            }
            if postings[gram]?.isEmpty == true { postings[gram] = nil }
        }
    }

    mutating func removeAll() {
        postings.removeAll()
        gramsByRecord.removeAll()
        recordCount = 0
    }

    /// Records sharing at least `minimumShared` grams with the query, ranked
    /// by query-gram coverage. Returns empty for queries with no trigrams.
    func hits(for normalizedQuery: String, minimumShared: Int? = nil, limit: Int = 200) -> [Hit] {
        guard limit > 0 else { return [] }
        let grams = Array(Set(SearchEditDistance.trigrams(normalizedQuery)))
        guard !grams.isEmpty else { return [] }
        let threshold = minimumShared ?? max(1, grams.count / 3)
        var shared: [Int: (count: Int, fields: Set<SearchIndexedField>)] = [:]
        for gram in grams {
            guard let gramPostings = postings[gram] else { continue }
            for posting in gramPostings {
                shared[posting.record, default: (0, [])].count += 1
                shared[posting.record, default: (0, [])].fields.insert(posting.field)
            }
        }
        return shared
            .filter { $0.value.count >= threshold }
            .map { record, entry in
                Hit(record: record, fields: entry.fields, sharedGrams: entry.count,
                    coverage: Double(entry.count) / Double(grams.count))
            }
            .filter { $0.coverage >= Self.minimumCoverage }
            .sorted { lhs, rhs in
                lhs.coverage != rhs.coverage ? lhs.coverage > rhs.coverage : lhs.record < rhs.record
            }
            .prefix(limit)
            .map { $0 }
    }

    /// True when at least one record shares every trigram of the text — a
    /// cheap membership probe before running a full substring scan.
    func contains(substring normalizedText: String) -> Bool {
        let grams = SearchEditDistance.trigrams(normalizedText)
        guard let first = grams.first, let seed = postings[first] else { return false }
        var survivors = Set(seed.map(\.record))
        for gram in grams.dropFirst() {
            guard let others = postings[gram] else { return false }
            survivors.formIntersection(others.map(\.record))
            if survivors.isEmpty { return false }
        }
        return true
    }

    private mutating func add(_ gram: String, record: Int, field: SearchIndexedField) {
        var bucket = postings[gram] ?? []
        guard bucket.count < Self.maximumPostingsPerGram else { return }
        bucket.insert(Posting(record: record, field: field))
        postings[gram] = bucket
    }
}
