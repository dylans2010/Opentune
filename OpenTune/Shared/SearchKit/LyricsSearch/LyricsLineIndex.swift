import Foundation

/// One indexed lyric line: which song it belongs to, its zero-based line
/// number, and its character offset inside the song's normalized lyric text
/// so callers can slice a snippet window without re-scanning.
struct LyricsLinePosting: Hashable, Sendable {
    var videoId: String
    var line: Int
    var offset: Int
}

/// A line-level hit: how many distinct query tokens the line carries.
struct LyricsLineMatch: Hashable, Sendable {
    var videoId: String
    var line: Int
    var offset: Int
    var matchedTokens: Int
}

/// In-memory inverted index mapping normalized lyric tokens to the individual
/// lines that contain them. Complements the document-level lyrics index —
/// callers can jump straight to the matching line instead of scanning whole
/// lyric bodies for a snippet.
struct LyricsLineIndex: Sendable {
    static let maximumPostingsPerToken = 4_000

    private var postings: [String: Set<LyricsLinePosting>] = [:]
    private var linesBySong: [String: [Int: [String]]] = [:]

    var indexedTokenCount: Int { postings.count }
    var songCount: Int { linesBySong.count }
    var isEmpty: Bool { linesBySong.isEmpty }

    /// Indexes a prepared lyric text under `videoId`. Re-indexing replaces the
    /// song's previous lines.
    mutating func index(videoId: String, prepared: LyricsPreparedText) {
        guard !videoId.isEmpty, !prepared.normalized.isEmpty else { return }
        remove(videoId: videoId)
        var lineTokens: [Int: [String]] = [:]
        var offset = 0
        for (line, raw) in prepared.normalized.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let key = String(raw)
            let tokens = Set(key.split(separator: " ").map(String.init))
            lineTokens[line] = Array(tokens)
            for token in tokens {
                add(token, posting: LyricsLinePosting(videoId: videoId, line: line, offset: offset))
            }
            offset += raw.count + 1
        }
        linesBySong[videoId] = lineTokens
    }

    mutating func remove(videoId: String) {
        guard let lineTokens = linesBySong.removeValue(forKey: videoId) else { return }
        for (line, tokens) in lineTokens {
            // The exact offset is recomputed cheaply per token removal by
            // filtering postings instead of storing reverse maps.
            for token in tokens {
                postings[token] = postings[token]?.filter { !($0.videoId == videoId && $0.line == line) }
                if postings[token]?.isEmpty == true { postings[token] = nil }
            }
        }
    }

    mutating func removeAll() {
        postings.removeAll()
        linesBySong.removeAll()
    }

    /// Lines containing at least one query token, ranked by distinct-token
    /// coverage then document order. `limit` bounds the result.
    func matches(for terms: LyricsQueryTerms, limit: Int) -> [LyricsLineMatch] {
        guard limit > 0, !terms.isEmpty else { return [] }
        var counts: [LyricsLinePosting: Int] = [:]
        for token in Set(terms.tokens) {
            guard let hits = postings[token] else { continue }
            for posting in hits {
                counts[posting, default: 0] += 1
            }
        }
        return counts
            .map { posting, count in
                LyricsLineMatch(videoId: posting.videoId, line: posting.line, offset: posting.offset, matchedTokens: count)
            }
            .sorted { lhs, rhs in
                if lhs.matchedTokens != rhs.matchedTokens { return lhs.matchedTokens > rhs.matchedTokens }
                if lhs.videoId != rhs.videoId { return lhs.videoId < rhs.videoId }
                return lhs.line < rhs.line
            }
            .prefix(limit)
            .map { $0 }
    }

    /// Every distinct token indexed for a song's line — what `remove` cleans.
    func tokens(videoId: String, line: Int) -> [String] {
        linesBySong[videoId]?[line] ?? []
    }

    private mutating func add(_ token: String, posting: LyricsLinePosting) {
        var bucket = postings[token] ?? []
        guard bucket.count < Self.maximumPostingsPerToken else { return }
        bucket.insert(posting)
        postings[token] = bucket
    }
}
