import Foundation

enum SearchIndexFuzzyLookup {
    static let minimumSimilarity = 0.7
    static let minimumTextLength = 3

    static func grams(for text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for gram in SearchEditDistance.trigrams(text) where seen.insert(gram).inserted {
            result.append(gram)
            if result.count == SearchIndexQueryBuilder.trigramSlots { break }
        }
        return result
    }

    static func minimumSharedGrams(for text: String, gramCount: Int) -> Int {
        isUnsegmented(text) ? 1 : max(2, gramCount / 3)
    }

    static func score(text: String, tokens: [String], normTitle: String, normArtist: String) -> Double? {
        guard !text.isEmpty, !normTitle.isEmpty else { return nil }
        var best = boundedSimilarity(text, normTitle)
        if !normArtist.isEmpty, normArtist != normTitle {
            best = max(best, boundedSimilarity(text, normArtist))
            if tokens.count > 1 {
                best = max(best, boundedSimilarity(text, normTitle + " " + normArtist))
                best = max(best, boundedSimilarity(text, normArtist + " " + normTitle))
            }
        }
        if best >= minimumSimilarity { return best }
        if isUnsegmented(text), text.count >= 2, normTitle.contains(text) || normArtist.contains(text) {
            return 0.8
        }
        guard !tokens.isEmpty else { return nil }
        let candidates = SearchText.tokens(ofNormalized: normTitle) + SearchText.tokens(ofNormalized: normArtist)
        var edits = 0
        var length = 0
        for token in tokens {
            guard let cost = bestCost(of: token, in: candidates) else { return nil }
            edits += cost
            length += token.unicodeScalars.count
        }
        guard length > 0 else { return nil }
        let quality = 1 - Double(edits) / Double(length)
        return quality >= 0.6 ? quality : nil
    }

    static func isUnsegmented(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x2E80...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3134F:
                return true
            default:
                return false
            }
        }
    }

    static func boundedSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(lhs.unicodeScalars)
        let b = Array(rhs.unicodeScalars)
        let longest = max(a.count, b.count)
        guard longest > 0 else { return 1 }
        let limit = Int(Double(longest) * (1 - minimumSimilarity))
        guard abs(a.count - b.count) <= limit, let edits = SearchEditDistance.distance(a, b, limit: limit) else { return 0 }
        return 1 - Double(edits) / Double(longest)
    }

    private static func bestCost(of token: String, in candidates: [String]) -> Int? {
        var best: Int?
        for candidate in candidates {
            if candidate == token { return 0 }
            if token.count >= 2, candidate.hasPrefix(token) {
                best = 0
                continue
            }
            if let cost = SearchEditDistance.fuzzyTokenMatch(token, candidate), cost < (best ?? Int.max) {
                best = cost
            }
            if token.count >= 4,
               SearchPhoneticEncoder.tokenKey(for: token) == SearchPhoneticEncoder.tokenKey(for: candidate) {
                best = min(best ?? Int.max, 1)
            }
        }
        return best
    }
}

extension SearchIndex {
    func fuzzyRows(_ plan: SearchIndexQueryPlan, limit: Int, in database: SearchDatabase) throws -> [SearchIndexRow] {
        let text = plan.primaryText
        guard limit > 0, text.unicodeScalars.count >= SearchIndexFuzzyLookup.minimumTextLength else { return [] }
        let grams = SearchIndexFuzzyLookup.grams(for: text)
        var candidates: [SearchIndexRow] = []
        var seen = Set<Int64>()
        if grams.count >= 2 {
            var values: [SearchDatabaseValue] = [
                .int(SearchIndexFuzzyLookup.minimumSharedGrams(for: text, gramCount: grams.count)),
                .integer(plan.kindMask),
                .integer(plan.flagMask),
                .int(max(1, configuration.fuzzyCandidateLimit))
            ]
            for slot in 0..<SearchIndexQueryBuilder.trigramSlots {
                values.append(slot < grams.count ? .text(grams[slot]) : .null)
            }
            for row in try rows(SearchIndexQueryBuilder.trigramCandidates, values, in: database) where seen.insert(row.id).inserted {
                candidates.append(row)
            }
        }

        let tokens = plan.fuzzyTokens
        let phoneticKeys = Array(Set(
            tokens.compactMap { token in
                token.unicodeScalars.count >= 4 ? SearchPhoneticEncoder.tokenKey(for: token) : nil
            }
        )).sorted()
        if !phoneticKeys.isEmpty {
            var values: [SearchDatabaseValue] = [
                .int(1),
                .integer(plan.kindMask),
                .integer(plan.flagMask),
                .int(max(1, configuration.fuzzyCandidateLimit))
            ]
            for slot in 0..<SearchIndexQueryBuilder.phoneticSlots {
                values.append(slot < phoneticKeys.count ? .text(phoneticKeys[slot]) : .null)
            }
            for row in try rows(SearchIndexQueryBuilder.phoneticCandidates, values, in: database) where seen.insert(row.id).inserted {
                candidates.append(row)
            }
        }
        guard !candidates.isEmpty else { return [] }

        var scored: [(row: SearchIndexRow, score: Double, order: Int)] = []
        for (order, row) in candidates.enumerated() {
            if order % 32 == 31, Task.isCancelled { return [] }
            if let score = SearchIndexFuzzyLookup.score(text: text, tokens: tokens, normTitle: row.normTitle, normArtist: row.normArtist) {
                scored.append((row, score, order))
            }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        return scored.prefix(limit).map(\.row)
    }
}
