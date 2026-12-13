import Foundation

/// Snippet match-quality scoring for lyric results.
///
/// `lyricMatchQuality` is whatever the provider assigned; this recomputes
/// a verifiable quality from the snippet itself — how many query tokens
/// it covers and how tightly those tokens cluster (a real lyric-line hit
/// shows a consecutive run, scattered words do not).
enum SemanticLyricSnippetQuality {
    static func score(snippet: String?, query: String) -> Double {
        guard let snippet, !snippet.isEmpty else { return 0 }
        let snippetTokens = SearchText.tokens(snippet)
        let queryTokens = SearchText.tokens(query)
        guard !queryTokens.isEmpty, !snippetTokens.isEmpty else { return 0 }
        let querySet = Set(queryTokens)
        let covered = queryTokens.filter { snippetTokens.contains($0) }.count
        let coverage = Double(covered) / Double(queryTokens.count)
        var bestRun = 0
        var run = 0
        for token in snippetTokens {
            if querySet.contains(token) {
                run += 1
                bestRun = max(bestRun, run)
            } else {
                run = 0
            }
        }
        let density = Double(bestRun) / Double(min(queryTokens.count, snippetTokens.count))
        return min(1, 0.6 * coverage + 0.4 * density)
    }

    /// Rescales a candidate's `lyricMatchQuality` by the snippet's own
    /// measured quality — protects ranking from inflated provider scores.
    static func recalibrate(_ candidate: SearchCandidate, query: String) -> SearchCandidate {
        var candidate = candidate
        if candidate.lyricMatchQuality != nil {
            let measured = score(snippet: candidate.lyricSnippet, query: query)
            candidate.lyricMatchQuality = measured
        }
        return candidate
    }
}
