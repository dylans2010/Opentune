import Foundation

/// The tightest window of a normalized lyric text covering all query terms:
/// where it sits, how many terms it covers, and a 0...1 score that decays as
/// the matched terms spread further apart.
struct LyricsProximityMatch: Sendable {
    var start: Int
    var end: Int
    var span: Int
    var coveredTerms: Int
    var score: Double
}

/// Positional scoring for lyrics: a query's terms clustered within a short
/// window score near 1, the same terms scattered across the song decay
/// smoothly toward the partial-coverage floor.
enum LyricsProximityScorer {
    /// Score floor when only a fraction of terms could be placed in a window.
    static let partialCoverageCeiling = 0.45
    /// Windows tighter than this many characters score perfectly.
    static let idealSpan = 60
    /// Windows wider than this score 0 even at full coverage.
    static let maximumUsefulSpan = 600

    /// Sorted character offsets at which each term occurs in the text.
    static func termOffsets(_ terms: [String], in normalizedText: String) -> [String: [Int]] {
        var result: [String: [Int]] = [:]
        for term in Set(terms) where !term.isEmpty {
            var offsets: [Int] = []
            var searchStart = normalizedText.startIndex
            while let range = normalizedText.range(of: term, range: searchStart..<normalizedText.endIndex) {
                offsets.append(normalizedText.distance(from: normalizedText.startIndex, to: range.lowerBound))
                searchStart = normalizedText.index(range.lowerBound, offsetBy: 1)
            }
            result[term] = offsets
        }
        return result
    }

    /// Finds the minimum-span window containing at least one occurrence of
    /// every term. Terms absent from the text are reported in
    /// `coveredTerms` but cannot anchor the window.
    static func bestMatch(terms: [String], in normalizedText: String) -> LyricsProximityMatch? {
        let offsets = termOffsets(terms, in: normalizedText).filter { !$0.value.isEmpty }
        guard !offsets.isEmpty else { return nil }
        let covered = offsets.count
        var events: [(position: Int, term: String)] = []
        for (term, positions) in offsets {
            for position in positions {
                events.append((position, term))
            }
        }
        events.sort { $0.position < $1.position }
        // Sliding window over the flattened event list: shrink while every
        // term still appears inside, grow until all terms are covered.
        var counts: [String: Int] = [:]
        var have = 0
        var left = 0
        var best: (start: Int, end: Int)?
        for right in events.indices {
            let term = events[right].term
            counts[term, default: 0] += 1
            if counts[term] == 1 { have += 1 }
            while have == covered {
                let window = (events[left].position, events[right].position)
                if best == nil || window.1 - window.0 < best!.end - best!.start {
                    best = (window.0, window.1)
                }
                let drop = events[left].term
                counts[drop]! -= 1
                if counts[drop] == 0 { have -= 1 }
                left += 1
            }
        }
        guard let best else { return nil }
        let span = best.end - best.start
        let coverage = Double(covered) / Double(terms.count)
        var score: Double
        if span <= idealSpan {
            score = 1
        } else if span >= maximumUsefulSpan {
            score = covered == terms.count ? 0 : partialCoverageCeiling * coverage
        } else {
            let decay = 1 - Double(span - idealSpan) / Double(maximumUsefulSpan - idealSpan)
            score = partialCoverageCeiling + (1 - partialCoverageCeiling) * decay
        }
        if covered < terms.count {
            score = min(score, partialCoverageCeiling) * coverage
        }
        return LyricsProximityMatch(start: best.start, end: best.end, span: span, coveredTerms: covered, score: score)
    }
}
