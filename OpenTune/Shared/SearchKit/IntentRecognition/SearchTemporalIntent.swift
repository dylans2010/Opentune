import Foundation

/// A release-window constraint expressed in natural language.
struct SearchReleaseWindow: Hashable, Sendable {
    /// Absolute year bounds when the query named a period.
    var yearRange: ClosedRange<Int>?
    /// For "new"/"latest"/"recent": releases younger than this many days.
    var maximumAgeDays: Int?
    /// Preferred result ordering.
    var ordering: Ordering

    enum Ordering: String, Hashable, Sendable {
        case newest
        case oldest
        case any
    }

    /// The earliest release date implied by the window, if any.
    var minimumReleaseDate: Date? {
        if let maximumAgeDays {
            return Date(timeIntervalSinceNow: -TimeInterval(maximumAgeDays * 86_400))
        }
        guard let yearRange else { return nil }
        var components = DateComponents()
        components.year = yearRange.lowerBound
        components.month = 1
        components.day = 1
        return Calendar(identifier: .gregorian).date(from: components)
    }
}

/// A temporal intent detected in free text.
enum SearchTemporalIntent: Hashable, Sendable {
    /// "new songs", "latest albums", "fresh tracks" — newest first, recent window.
    case latest(SearchEntityKind?)
    /// "recent releases", "this week/month" — bounded to `days`.
    case recent(days: Int)
    /// "from the 80s", "90s hip hop" — a decade window.
    case era(ClosedRange<Int>)
    /// "released this year", "from 2019" — a single year.
    case releasedIn(Int)
    /// "old songs", "throwbacks", "classic hits" — older material preferred.
    case throwback

    var window: SearchReleaseWindow {
        let latestYear = Calendar(identifier: .gregorian).component(.year, from: Date())
        switch self {
        case .latest:
            return SearchReleaseWindow(yearRange: nil, maximumAgeDays: 540, ordering: .newest)
        case let .recent(days):
            return SearchReleaseWindow(yearRange: nil, maximumAgeDays: days, ordering: .newest)
        case let .era(range):
            return SearchReleaseWindow(yearRange: range, maximumAgeDays: nil, ordering: .any)
        case let .releasedIn(year):
            return SearchReleaseWindow(yearRange: year...year, maximumAgeDays: nil, ordering: .any)
        case .throwback:
            return SearchReleaseWindow(
                yearRange: SearchQueryVocabulary.earliestYear...max(latestYear - 15, SearchQueryVocabulary.earliestYear),
                maximumAgeDays: nil,
                ordering: .oldest
            )
        }
    }
}

/// Detects natural-language temporal intents ("new songs", "latest albums",
/// "from the 80s") that the structural parser's year-range pass cannot see
/// because freshness words are treated as function words.
struct SearchTemporalIntentDetector: Sendable {
    private static let freshnessWords: Set<String> = ["new", "newest", "latest", "fresh", "recent", "recently", "brand"]
    private static let throwbackWords: Set<String> = ["old", "older", "oldest", "classic", "classics", "throwback", "throwbacks", "retro", "vintage", "oldies"]

    init() {}

    func detect(in raw: String) -> SearchTemporalIntent? {
        let tokens = SearchText.tokens(raw)
        guard !tokens.isEmpty else { return nil }
        let latestYear = Calendar(identifier: .gregorian).component(.year, from: Date())
        let entityKind = tokens.lazy.compactMap {
            SearchQueryVocabulary.hardTypeWords[$0] ?? SearchQueryVocabulary.singularTypeWords[$0]
        }.first

        // Explicit relative windows.
        if SearchText.containsTokenSequence(["this", "year"], in: tokens) {
            return .releasedIn(latestYear)
        }
        if SearchText.containsTokenSequence(["last", "year"], in: tokens) {
            return .releasedIn(latestYear - 1)
        }
        if SearchText.containsTokenSequence(["this", "month"], in: tokens)
            || SearchText.containsTokenSequence(["this", "week"], in: tokens) {
            return .recent(days: 31)
        }
        if SearchText.containsTokenSequence(["last", "month"], in: tokens) {
            return .recent(days: 62)
        }

        // Marked eras and years: reuse the vocabulary's decade/year tables.
        for (index, token) in tokens.enumerated() {
            if let decade = SearchQueryVocabulary.decadeStart(for: token) {
                return .era(decade...(decade + 9))
            }
            if let year = SearchQueryVocabulary.year(for: token, latest: latestYear) {
                let precededByMarker = index > 0
                    && SearchQueryVocabulary.periodMarkers.contains(tokens[index - 1])
                let followedByRelease = index + 1 < tokens.count
                    && (tokens[index + 1] == "release" || tokens[index + 1] == "releases")
                if precededByMarker || followedByMarkerRelease(tokens, index) || followedByRelease {
                    return .releasedIn(year)
                }
            }
        }

        // Freshness and throwback words, ranked by position.
        var freshnessAt: Int?
        var throwbackAt: Int?
        for (index, token) in tokens.enumerated() {
            if freshnessAt == nil, Self.freshnessWords.contains(token) { freshnessAt = index }
            if throwbackAt == nil, Self.throwbackWords.contains(token) { throwbackAt = index }
        }
        if let freshnessAt {
            // "recent releases" / "recently released" → bounded recency window.
            if tokens[freshnessAt] == "recent" || tokens[freshnessAt] == "recently" {
                return .recent(days: 180)
            }
            return .latest(entityKind)
        }
        if throwbackAt != nil { return .throwback }
        return nil
    }

    private func followedByMarkerRelease(_ tokens: [String], _ index: Int) -> Bool {
        index + 1 < tokens.count && tokens[index + 1] == "era"
    }
}
