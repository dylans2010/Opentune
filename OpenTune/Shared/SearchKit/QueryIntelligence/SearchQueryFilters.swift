import Foundation

extension SearchQueryParser {
    struct Period {
        var range: ClosedRange<Int>
        var span: Range<Int>
        var isMarked: Bool
    }

    mutating func recognizeFilters() {
        if hasExplicitSimilarity {
            isNaturalLanguage = true
            return
        }
        let period = strongPeriod()
        let weakYear = weakYearIndex(excluding: period?.span)
        var classes = [TokenClass?](repeating: nil, count: tokens.count)
        var genreLabels: [String] = []
        var moodLabels: [String] = []
        var usesTypeWord = false
        var index = 0
        while index < tokens.count {
            if removed[index], index != typeWordIndex {
                index += 1
                continue
            }
            if locked[index] {
                classes[index] = .other
                index += 1
                continue
            }
            if let period, period.span.contains(index) {
                classes[index] = .period
                index += 1
                continue
            }
            if index == weakYear {
                classes[index] = .weakYear
                index += 1
                continue
            }
            if let phrase = vocabularyPhrase(at: index, period: period, weakYear: weakYear) {
                let family: TokenClass = phrase.family == .genre ? .genre : .mood
                for offset in phrase.tokens.indices {
                    if index + offset == typeWordIndex {
                        usesTypeWord = true
                    } else {
                        classes[index + offset] = family
                    }
                }
                if phrase.family == .genre {
                    if !genreLabels.contains(phrase.label) { genreLabels.append(phrase.label) }
                } else if !moodLabels.contains(phrase.label) {
                    moodLabels.append(phrase.label)
                }
                index += phrase.tokens.count
                continue
            }
            if index != typeWordIndex {
                let word = tokens[index]
                if SearchQueryVocabulary.musicNouns.contains(word) {
                    classes[index] = .noun
                } else if SearchQueryVocabulary.functionWords.contains(word) {
                    classes[index] = .function
                } else {
                    classes[index] = .other
                }
            }
            index += 1
        }

        let classified = classes.compactMap { $0 }
        let otherCount = classified.count(where: { $0 == .other })
        let nounCount = classified.count(where: { $0 == .noun })
        let functionCount = classified.count(where: { $0 == .function })
        let labelCount = genreLabels.count + moodLabels.count
        let filterCount = labelCount + (period == nil ? 0 : 1)
        let hasNoun = nounCount > 0 || (typeHint != nil && typeHint != .radioStation)
        let isPureVocabulary = otherCount == 0 && !classified.isEmpty
        let isStructural = hasDescriptiveOpener
            || (classified.count >= 4 && functionCount >= 2 && nounCount >= 1 && otherCount * 2 <= classified.count)
        let weakYearCounts = weakYear != nil
            && ((isPureVocabulary && (filterCount >= 1 || hasNoun)) || (isStructural && filterCount >= 1))
        let totalFilters = filterCount + (weakYearCounts ? 1 : 0)
        let isDescriptive = isStructural
            || (isPureVocabulary && totalFilters >= 1 && hasNoun)
            || (isPureVocabulary && totalFilters >= 2)
        isNaturalLanguage = isDescriptive

        if isDescriptive {
            guard totalFilters >= 1 else { return }
            genres = genreLabels
            moods = moodLabels
            if let period {
                yearRange = period.range
            } else if weakYearCounts, let weakYear, let year = SearchQueryVocabulary.year(for: tokens[weakYear], latest: latestYear) {
                yearRange = year...year
            }
            for position in tokens.indices {
                switch classes[position] {
                case .genre, .mood, .period: removed[position] = true
                case .weakYear where weakYearCounts: removed[position] = true
                default: break
                }
            }
            stripEdges(classes)
            return
        }

        if isPureVocabulary, labelCount == 1, period == nil {
            genres = genreLabels
            moods = moodLabels
            if let typeWordIndex, usesTypeWord {
                removed[typeWordIndex] = false
                self.typeWordIndex = nil
                typeHint = nil
            }
        } else if isPureVocabulary, labelCount == 0, let period {
            yearRange = period.range
        } else if let period, period.isMarked, otherCount >= 1 {
            yearRange = period.range
            remove(period.span)
        }
    }

    private var hasDescriptiveOpener: Bool {
        guard tokens.count >= 3 else { return false }
        return SearchQueryVocabulary.descriptiveOpeners.contains { opener in
            opener.count < tokens.count && matches(opener, at: 0)
        }
    }

    private mutating func stripEdges(_ classes: [TokenClass?]) {
        for position in tokens.indices where !removed[position] {
            guard classes[position] == .noun || classes[position] == .function else { break }
            removed[position] = true
        }
        for position in tokens.indices.reversed() where !removed[position] {
            guard classes[position] == .noun || classes[position] == .function else { break }
            removed[position] = true
        }
    }

    private func vocabularyPhrase(at index: Int, period: Period?, weakYear: Int?) -> SearchVocabularyPhrase? {
        guard index != typeWordIndex, let candidates = SearchQueryVocabulary.phrasesByFirstToken[tokens[index]] else { return nil }
        for phrase in candidates {
            guard index + phrase.tokens.count <= tokens.count else { continue }
            var isMatch = true
            for offset in phrase.tokens.indices {
                let position = index + offset
                let isAvailable = isFree(position) || (position == typeWordIndex && !locked[position])
                if !isAvailable || tokens[position] != phrase.tokens[offset] || position == weakYear
                    || period?.span.contains(position) == true {
                    isMatch = false
                    break
                }
            }
            if isMatch { return phrase }
        }
        return nil
    }

    private func weakYearIndex(excluding span: Range<Int>?) -> Int? {
        let candidates = freeIndices.filter {
            span?.contains($0) != true && SearchQueryVocabulary.year(for: tokens[$0], latest: latestYear) != nil
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    private func strongPeriod() -> Period? {
        for index in freeIndices {
            let word = tokens[index]
            if let decade = SearchQueryVocabulary.decadeStart(for: word) {
                var range = decade...(decade + 9)
                var start = index
                var isMarked = false
                if isFree(start - 1), SearchQueryVocabulary.decadeModifiers.contains(tokens[start - 1]) {
                    switch tokens[start - 1] {
                    case "early": range = decade...(decade + 3)
                    case "mid": range = (decade + 4)...(decade + 6)
                    default: range = (decade + 7)...(decade + 9)
                    }
                    start -= 1
                    isMarked = true
                }
                if isFree(start - 1), tokens[start - 1] == "the" { start -= 1 }
                if isFree(start - 1), SearchQueryVocabulary.decadeMarkers.contains(tokens[start - 1]) {
                    start -= 1
                    isMarked = true
                }
                return Period(range: range, span: start..<(index + 1), isMarked: isMarked)
            }
            guard let year = SearchQueryVocabulary.year(for: word, latest: latestYear) else { continue }
            if isFree(index + 1), let end = SearchQueryVocabulary.year(for: tokens[index + 1], latest: latestYear),
               end > year, hasDash(between: year, and: end) {
                return Period(range: year...end, span: rangeStart(before: index)..<(index + 2), isMarked: true)
            }
            if isFree(index + 1), isFree(index + 2),
               let end = SearchQueryVocabulary.year(for: tokens[index + 2], latest: latestYear), end > year {
                let joiner = tokens[index + 1]
                let isBetween = joiner == "and" && isFree(index - 1) && tokens[index - 1] == "between"
                if SearchQueryVocabulary.rangeJoiners.contains(joiner) || isBetween {
                    return Period(range: year...end, span: rangeStart(before: index)..<(index + 3), isMarked: true)
                }
            }
            guard isFree(index - 1), SearchQueryVocabulary.periodMarkers.contains(tokens[index - 1]) else { continue }
            let marker = tokens[index - 1]
            var start = index - 1
            if marker == "in", isFree(start - 1), tokens[start - 1] == "released" { start -= 1 }
            guard tokens.count > index + 1 - start else { continue }
            let range: ClosedRange<Int>
            switch marker {
            case "since": range = year...max(year, latestYear)
            case "after": range = min(year + 1, latestYear)...latestYear
            case "before": range = SearchQueryVocabulary.earliestYear...max(SearchQueryVocabulary.earliestYear, year - 1)
            default: range = year...year
            }
            return Period(range: range, span: start..<(index + 1), isMarked: true)
        }
        return nil
    }

    private func rangeStart(before index: Int) -> Int {
        isFree(index - 1) && (tokens[index - 1] == "from" || tokens[index - 1] == "between") ? index - 1 : index
    }

    private func hasDash(between first: Int, and second: Int) -> Bool {
        for dash in ["-", "\u{2013}", "\u{2014}"] {
            if exactKey.contains("\(first)\(dash)\(second)") || exactKey.contains("\(first) \(dash) \(second)") { return true }
        }
        return false
    }
}
