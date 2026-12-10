import Foundation

struct SearchFuzzyQuery: Sendable {
    let normalized: String
    let scalars: [Unicode.Scalar]
    let compact: String
    let collapsed: String
    let tokens: [[Unicode.Scalar]]
    let phoneticTokenKeys: [String]
    let phoneticCompactKey: String
    let limit: Int

    init(tokens: [String], normalized: String) {
        self.normalized = normalized
        scalars = Array(normalized.unicodeScalars)
        compact = normalized.filter { $0 != " " }
        collapsed = SearchText.collapsingRepeats(compact, maxRun: 1)
        self.tokens = tokens.map { Array($0.unicodeScalars) }
        phoneticTokenKeys = tokens.map(SearchPhoneticEncoder.tokenKey(for:))
        phoneticCompactKey = SearchPhoneticEncoder.tokenKey(for: compact)
        limit = SearchEditDistance.allowedEdits(forLength: scalars.count)
    }
}

struct SearchFuzzyMatcher: Sendable {
    static let compactScore = 0.96
    static let collapsedScore = 0.92
    static let phoneticScore = 0.86

    init() {}

    func score(queryTokens: [String], queryNormalized: String, candidateFields: [String]) -> Double? {
        score(SearchFuzzyQuery(tokens: queryTokens, normalized: queryNormalized), candidateFields: candidateFields)
    }

    func score(_ query: SearchFuzzyQuery, candidateFields: [String]) -> Double? {
        guard !query.normalized.isEmpty else { return nil }
        var best: Double?
        for field in candidateFields where !field.isEmpty {
            if let value = score(query, field: field), value > (best ?? 0) {
                best = value
                if value >= 1 { break }
            }
        }
        return best
    }

    func score(_ query: SearchFuzzyQuery, field: String) -> Double? {
        if field == query.normalized { return 1 }
        let whole = wholeScore(query, field: field)
        if let whole, whole >= Self.compactScore { return whole }
        let token = tokenScore(query, field: field)
        switch (whole, token) {
        case let (whole?, token?): return max(whole, token)
        case let (whole?, nil): return whole
        case let (nil, token?): return token
        case (nil, nil): return nil
        }
    }

    func isTypo(of query: String, _ candidate: String) -> Bool {
        let a = Array(query.unicodeScalars)
        let b = Array(candidate.unicodeScalars)
        let limit = SearchEditDistance.allowedEdits(forLength: a.count)
        guard a != b, Self.isPlausible(a, b, limit: limit) else { return false }
        return SearchEditDistance.distance(a, b, limit: limit) != nil
    }

    private func wholeScore(_ query: SearchFuzzyQuery, field: String) -> Double? {
        let scalars = Array(field.unicodeScalars)
        let spaceBudget = max(query.tokens.count, 1) + 2
        guard abs(scalars.count - query.scalars.count) <= query.limit + spaceBudget else { return nil }
        let compact = field.filter { $0 != " " }
        if compact == query.compact { return Self.compactScore }
        if abs(compact.unicodeScalars.count - query.compact.unicodeScalars.count) <= 6,
           SearchText.collapsingRepeats(compact, maxRun: 1) == query.collapsed {
            return Self.collapsedScore
        }
        if query.compact.unicodeScalars.count >= 4,
           !query.phoneticCompactKey.isEmpty,
           SearchPhoneticEncoder.tokenKey(for: compact) == query.phoneticCompactKey {
            return Self.phoneticScore
        }
        guard Self.isPlausible(query.scalars, scalars, limit: query.limit),
              let edits = SearchEditDistance.distance(query.scalars, scalars, limit: query.limit) else { return nil }
        return 1 - Double(edits) / Double(max(query.scalars.count, scalars.count))
    }

    private func tokenScore(_ query: SearchFuzzyQuery, field: String) -> Double? {
        guard !query.tokens.isEmpty else { return nil }
        let fieldTokenStrings = field.split(separator: " ").map(String.init)
        let fieldTokens = fieldTokenStrings.map { Array($0.unicodeScalars) }
        guard !fieldTokens.isEmpty else { return nil }
        var total = 0.0
        for (tokenIndex, token) in query.tokens.enumerated() {
            let limit = SearchEditDistance.allowedEdits(forLength: token.count)
            let queryPhonetic = tokenIndex < query.phoneticTokenKeys.count ? query.phoneticTokenKeys[tokenIndex] : ""
            var best = 0.0
            for (fieldTokenIndex, fieldToken) in fieldTokens.enumerated() {
                if fieldToken == token {
                    best = 1
                    break
                }
                let fieldText = fieldTokenStrings[fieldTokenIndex]
                if token.count >= 4,
                   !queryPhonetic.isEmpty,
                   SearchPhoneticEncoder.tokenKey(for: fieldText) == queryPhonetic {
                    best = max(best, Self.phoneticScore)
                    continue
                }
                guard Self.isPlausible(token, fieldToken, limit: limit),
                      let edits = SearchEditDistance.distance(token, fieldToken, limit: limit) else { continue }
                best = max(best, 1 - Double(edits) / Double(max(token.count, fieldToken.count)))
            }
            guard best > 0 else { return nil }
            total += best
        }
        let mean = total / Double(query.tokens.count)
        let fit = min(1, Double(query.tokens.count) / Double(fieldTokens.count))
        return mean * (0.75 + 0.25 * fit)
    }

    static func isPlausible(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], limit: Int) -> Bool {
        guard limit > 0, abs(a.count - b.count) <= limit, let firstA = a.first, let firstB = b.first else { return false }
        if firstA == firstB { return true }
        if a.count >= 2, b.count >= 2, a[0] == b[1], a[1] == b[0] { return true }
        guard a.count >= 3, b.count >= 3 else { return false }
        for i in 0...(a.count - 3) {
            for j in 0...(b.count - 3) where a[i] == b[j] && a[i + 1] == b[j + 1] && a[i + 2] == b[j + 2] {
                return true
            }
        }
        return false
    }
}
