import Foundation

struct SearchMemoryLyrics: Sendable {
    var entity: SearchEntity
    var lyrics: LyricsPreparedText
    var translated: LyricsPreparedText?
    var contentHash: String
}

struct SearchMemoryIndex: Sendable {
    static let lyricsLimit = 300
    static let fuzzyEvaluationFactor = 6
    static let cancellationStride = 256

    private var library: [SearchIndexRecord] = []
    private var catalog: [String: SearchIndexRecord] = [:]
    private var catalogOrder: [String] = []
    private var lyrics: [String: SearchMemoryLyrics] = [:]
    private var lyricsOrder: [String] = []

    var isEmpty: Bool { library.isEmpty && catalog.isEmpty && lyrics.isEmpty }
    var isLibraryEmpty: Bool { library.isEmpty }
    var entityCount: Int { library.count + catalog.count }
    var lyricsCount: Int { lyrics.count }
    var lyricsVideoIDs: Set<String> { Set(lyrics.keys) }

    mutating func replaceLibrary(_ records: [SearchIndexRecord]) {
        library = records
        for record in records where catalog[record.entity.id] != nil {
            catalog[record.entity.id] = nil
        }
        catalogOrder.removeAll { catalog[$0] == nil }
    }

    mutating func ingest(_ records: [SearchIndexRecord], limit: Int) {
        let libraryIDs = Set(library.map(\.entity.id))
        for record in records where !libraryIDs.contains(record.entity.id) {
            if catalog.updateValue(record, forKey: record.entity.id) == nil {
                catalogOrder.append(record.entity.id)
            }
        }
        let excess = catalogOrder.count - max(0, limit)
        guard excess > 0 else { return }
        for identifier in catalogOrder.prefix(excess) {
            catalog[identifier] = nil
        }
        catalogOrder.removeFirst(excess)
    }

    mutating func storeLyrics(_ entry: SearchMemoryLyrics, limit: Int) {
        let identifier = entry.entity.providerIdentifier
        if lyrics[identifier]?.contentHash == entry.contentHash { return }
        if lyrics.updateValue(entry, forKey: identifier) == nil {
            lyricsOrder.append(identifier)
        }
        let excess = lyricsOrder.count - max(1, limit)
        guard excess > 0 else { return }
        for stale in lyricsOrder.prefix(excess) {
            lyrics[stale] = nil
        }
        lyricsOrder.removeFirst(excess)
    }

    mutating func removeAll() {
        self = SearchMemoryIndex()
    }

    func search(_ plan: SearchIndexQueryPlan, fuzzyLimit: Int) -> [SearchCandidate] {
        Self.match([library, catalogOrder.compactMap { catalog[$0] }], plan: plan, fuzzyLimit: fuzzyLimit)
    }

    func evidence(exactForms: [String], compactForms: [String], artistProbes: [String]) -> SearchIntentEvidence {
        var evidence = SearchIntentEvidence()
        var names = Set<String>()
        let probes = Set(artistProbes)
        for (offset, record) in [library, Array(catalog.values)].joined().enumerated() {
            if offset % Self.cancellationStride == 0, Task.isCancelled { break }
            if exactForms.contains(record.normTitle) || compactForms.contains(record.compactTitle),
               record.entity.kind != .playlist || record.draft.flags.contains(.inLibrary) {
                evidence.exactNameKinds.insert(record.entity.kind)
            }
            guard !probes.isEmpty, names.count < probes.count else { continue }
            let source = record.entity.kind == .artist ? record.normTitle : record.normArtist
            guard !source.isEmpty, artistProbes.contains(where: { source.contains($0) }) else { continue }
            for artist in record.artistNames where probes.contains(artist.name) {
                names.insert(artist.name)
            }
        }
        evidence.knownArtistNames = artistProbes.filter(names.contains)
        return evidence
    }

    func suggestions(prefix: String, limit: Int) -> [SearchSuggestion] {
        var builder = SearchSuggestionBuilder(limit: limit)
        let tokens = SearchText.tokens(ofNormalized: prefix)
        let queryPhoneticKeys = Set(tokens.compactMap { token in
                token.unicodeScalars.count >= 4 ? SearchPhoneticEncoder.tokenKey(for: token) : nil
            })
        for (offset, record) in [library, Array(catalog.values)].joined().enumerated() {
            if offset % Self.cancellationStride == 0, Task.isCancelled { break }
            let isLibrary = record.draft.flags.contains(.inLibrary)
            if record.normTitle.hasPrefix(prefix) {
                builder.add(text: record.entity.title, key: record.normTitle, entity: record.entity, isLibrary: isLibrary, plays: record.draft.playCount)
            } else if prefix.unicodeScalars.count >= SearchIndexFuzzyLookup.minimumTextLength,
                      !queryPhoneticKeys.isDisjoint(with: record.phoneticTokenKeys),
                      SearchIndexFuzzyLookup.score(text: prefix, tokens: tokens, normTitle: record.normTitle, normArtist: record.normArtist) != nil {
                let titleKeys = Set(SearchText.tokens(ofNormalized: record.normTitle).map(SearchPhoneticEncoder.tokenKey(for:)))
                let artistKeys = Set(SearchText.tokens(ofNormalized: record.normArtist).map(SearchPhoneticEncoder.tokenKey(for:)))
                if !queryPhoneticKeys.isDisjoint(with: titleKeys) {
                    builder.add(text: record.entity.title, key: record.normTitle, entity: record.entity, isLibrary: isLibrary, plays: record.draft.playCount)
                }
                if !queryPhoneticKeys.isDisjoint(with: artistKeys) {
                    for artist in record.artistNames {
                        builder.add(text: artist.display, key: artist.name, entity: nil, isLibrary: isLibrary, plays: record.draft.playCount)
                    }
                }
            }
            guard record.normArtist.contains(prefix) else { continue }
            for artist in record.artistNames where artist.name.hasPrefix(prefix) {
                builder.add(text: artist.display, key: artist.name, entity: nil, isLibrary: isLibrary, plays: record.draft.playCount)
            }
        }
        return builder.suggestions
    }

    func searchLyrics(_ terms: LyricsQueryTerms, limit: Int) -> [SearchCandidate] {
        var results: [SearchCandidate] = []
        for identifier in lyricsOrder.reversed() {
            if Task.isCancelled { return [] }
            guard let entry = lyrics[identifier] else { continue }
            guard terms.isSatisfied(byNormalized: entry.lyrics.normalized)
                || terms.isSatisfied(byNormalized: entry.translated?.normalized ?? "") else { continue }
            guard let match = LyricsSnippetBuilder.bestMatch(
                original: entry.lyrics.original, translated: entry.translated?.original, terms: terms, phraseMatched: false
            ) else { continue }
            results.append(SearchCandidate(entity: entry.entity, source: .lyrics, lyricSnippet: match.snippet, lyricMatchQuality: match.quality))
        }
        return Array(results.sorted { ($0.lyricMatchQuality ?? 0) > ($1.lyricMatchQuality ?? 0) }.prefix(limit))
    }

    static func scan(library: SearchLibrarySnapshot, plan: SearchIndexQueryPlan, fuzzyLimit: Int, recordLimit: Int) -> [SearchCandidate] {
        var builder = SearchLibraryDraftBuilder(library: library)
        builder.finish()
        var records: [SearchIndexRecord] = []
        records.reserveCapacity(min(recordLimit, builder.drafts.count))
        for (offset, draft) in builder.drafts.prefix(recordLimit).enumerated() {
            if offset % cancellationStride == 0, Task.isCancelled { return [] }
            records.append(SearchIndexRecord(draft))
        }
        return match([records], plan: plan, fuzzyLimit: fuzzyLimit)
    }

    static func match(_ groups: [[SearchIndexRecord]], plan: SearchIndexQueryPlan, fuzzyLimit: Int) -> [SearchCandidate] {
        guard plan.limit > 0 else { return [] }
        let probe = SearchMemoryProbe(plan: plan)
        var hits: [(record: SearchIndexRecord, tier: Int, score: Double)] = []
        var unmatched: [(group: Int, offset: Int)] = []
        let fuzzyBudget = max(1, fuzzyLimit) * fuzzyEvaluationFactor
        for (group, records) in groups.enumerated() {
            for (offset, record) in records.enumerated() {
                if offset % cancellationStride == 0, Task.isCancelled { return [] }
                guard (plan.kindMask >> record.kindCode) & 1 == 1,
                      record.draft.flags.rawValue & plan.flagMask == plan.flagMask else { continue }
                if let tier = probe.tier(of: record) {
                    hits.append((record, tier, 0))
                } else if plan.isScopedListing {
                    hits.append((record, 5, 0))
                } else if unmatched.count < fuzzyBudget, probe.isFuzzyCandidate(record) {
                    unmatched.append((group, offset))
                }
            }
        }
        if !plan.isScopedListing, hits.count < SearchIndex.fuzzyResultThreshold,
           plan.primaryText.unicodeScalars.count >= SearchIndexFuzzyLookup.minimumTextLength {
            let tokens = plan.fuzzyTokens
            for (order, position) in unmatched.enumerated() {
                if order % cancellationStride == 0, Task.isCancelled { return [] }
                let record = groups[position.group][position.offset]
                if let score = SearchIndexFuzzyLookup.score(text: plan.primaryText, tokens: tokens, normTitle: record.normTitle, normArtist: record.normArtist) {
                    hits.append((record, 4, score))
                }
            }
        }
        let ordered = hits.enumerated().sorted { lhs, rhs in
            let left = lhs.element
            let right = rhs.element
            if left.tier != right.tier { return left.tier < right.tier }
            if left.score != right.score { return left.score > right.score }
            if left.tier == 5 {
                let leftDate = left.record.draft.lastPlayed ?? .distantPast
                let rightDate = right.record.draft.lastPlayed ?? .distantPast
                if leftDate != rightDate { return leftDate > rightDate }
            }
            let leftLibrary = left.record.draft.flags.contains(.inLibrary)
            let rightLibrary = right.record.draft.flags.contains(.inLibrary)
            if leftLibrary != rightLibrary { return leftLibrary }
            if left.record.draft.playCount != right.record.draft.playCount {
                return left.record.draft.playCount > right.record.draft.playCount
            }
            return lhs.offset < rhs.offset
        }
        return ordered.prefix(plan.limit).map(\.element.record.candidate)
    }
}

struct SearchMemoryProbe {
    private let plan: SearchIndexQueryPlan
    private let tokenSets: [[(token: String, inner: String)]]
    private let initials: Set<Unicode.Scalar>
    private let phoneticKeys: Set<String>
    private let isUnsegmented: Bool

    init(plan: SearchIndexQueryPlan) {
        self.plan = plan
        tokenSets = ([plan.tokens] + plan.alternateTokenSets).map { set in set.map { ($0, " " + $0) } }
        initials = Set(plan.fuzzyTokens.compactMap(\.unicodeScalars.first))
        phoneticKeys = Set(plan.fuzzyTokens.compactMap { token in
            token.unicodeScalars.count >= 4 ? SearchPhoneticEncoder.tokenKey(for: token) : nil
        }.filter { !$0.isEmpty })
        isUnsegmented = SearchIndexFuzzyLookup.isUnsegmented(plan.primaryText)
    }

    func tier(of record: SearchIndexRecord) -> Int? {
        if plan.exactForms.contains(record.normTitle) || plan.compactForms.contains(record.compactTitle) { return 0 }
        if !record.normArtist.isEmpty, plan.exactForms.contains(record.normArtist) { return 1 }
        guard !plan.isScopedListing, !plan.tokens.isEmpty else { return nil }
        if record.normTitle.hasPrefix(plan.primaryText) { return 2 }
        let fields = [record.normTitle, record.normArtist, record.normAlbum, record.normGenre]
        for tokens in tokenSets {
            let matchesAll = tokens.allSatisfy { entry in
                fields.contains { $0.hasPrefix(entry.token) || $0.contains(entry.inner) }
            }
            if matchesAll { return 3 }
        }
        return nil
    }

    func isFuzzyCandidate(_ record: SearchIndexRecord) -> Bool {
        if isUnsegmented { return true }
        if !phoneticKeys.isEmpty, !record.phoneticTokenKeys.isDisjoint(with: phoneticKeys) { return true }
        for field in [record.normTitle, record.normArtist] {
            var atWordStart = true
            for scalar in field.unicodeScalars {
                if scalar == " " {
                    atWordStart = true
                } else {
                    if atWordStart, initials.contains(scalar) { return true }
                    atWordStart = false
                }
            }
        }
        return false
    }
}
