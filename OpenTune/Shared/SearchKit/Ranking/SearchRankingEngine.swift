import Foundation
import OpenTuneCore

struct SearchRankingContext: Sendable {
    var personalization: SearchPersonalizationContext?
    var now: Date
    var configuration: SearchConfiguration
}

struct SearchRankingEngine: Sendable {
    private let exactMatch = ExactMatchEngine()
    private let scorer = SearchRelevanceScorer()
    private let personalizer = SearchPersonalizationEngine()

    init() {}

    func rank(
        _ candidates: [SearchCandidate], query: SearchAnalyzedQuery, intent: SearchIntent, category: SearchCategory,
        context: SearchRankingContext
    ) -> [SearchRankedResult] {
        guard !candidates.isEmpty else { return [] }
        var profile = SearchQueryProfile(query: query, intent: intent)
        if category == .playlists { profile.wantsPlaylists = true }
        var candidates = candidates
        if let personalization = context.personalization {
            for index in candidates.indices {
                candidates[index].signals = SearchPersonalSignals.merged(
                    candidates[index].signals, personalization.signals(for: candidates[index].entity)
                )
            }
        }
        let fields = candidates.map { SearchCandidateFields(entity: $0.entity) }
        let corroboration = SearchCorroboration(candidates: candidates, fields: fields)
        let matches = fields.map { exactMatch.rawMatch($0, profile: profile) }
        let resolution = exactMatch.resolution(
            candidates: candidates, fields: fields, matches: matches, profile: profile, intent: intent,
            category: category, corroboration: corroboration
        )
        if Task.isCancelled { return [] }
        var textual = [SearchTextualMatch?](repeating: nil, count: candidates.count)
        var hasStrongMatch = false
        var hasWholeNameFuzzy = false
        for index in candidates.indices {
            if matches[index] != nil {
                hasStrongMatch = true
                continue
            }
            guard let match = scorer.textualMatch(fields[index], profile: profile) else { continue }
            textual[index] = match
            if match.tier <= .strongMetadata { hasStrongMatch = true }
            if match.isWholeName, !(fields[index].isCatalogPlaylist && !profile.wantsPlaylists) { hasWholeNameFuzzy = true }
        }
        let demotesPartials = hasWholeNameFuzzy && !hasStrongMatch
        let demotesNamesakes = resolution.kind == .artist && resolution.verifiedIndex != nil
        let listArtist = listArtist(profile: profile, fields: fields)
        let dropsUnsupportedLocal = !query.contentTokens.isEmpty
        var entries: [SearchRankingOrder.Entry] = []
        entries.reserveCapacity(candidates.count)
        for index in candidates.indices {
            if index & 63 == 63, Task.isCancelled { return [] }
            let candidate = candidates[index]
            let field = fields[index]
            let boost = personalizer.boost(for: candidate.signals, now: context.now)
            let auxiliary = SearchRelevanceScorer.auxiliary(candidate, fields: field, profile: profile)
            var (tier, relevance) = evaluate(
                candidate, index: index, fields: field, match: matches[index], textual: textual[index],
                profile: profile, resolution: resolution, auxiliary: auxiliary, demotesPartials: demotesPartials
            )
            if demotesNamesakes, tier == .exactName, candidate.entity.kind != .artist {
                tier = .strongMetadata
                relevance = min(relevance, 0.6)
            }
            if let listArtist, candidate.entity.kind == profile.listKind {
                if field.isCredited(to: listArtist) {
                    let position = Double(min(max(candidate.providerRank ?? 50, 0), 50)) / 50
                    tier = min(tier, .titleAndArtist)
                    relevance = max(relevance, 0.97 - 0.4 * position + 0.02 * auxiliary)
                } else if field.hasArtist(listArtist) {
                    tier = .strongMetadata
                    relevance = 0.75 + 0.1 * auxiliary
                } else if tier < .strongMetadata {
                    tier = .strongMetadata
                    relevance = min(relevance, 0.55)
                } else if tier == .strongMetadata {
                    relevance = min(relevance, 0.55)
                }
            }
            if !profile.quotedPhrases.isEmpty {
                let phrase = scorer.quotedPhraseMatch(candidate, fields: field, profile: profile)
                if !phrase.contained {
                    tier = .weak
                    relevance *= 0.3
                } else if phrase.inMetadata, tier > .strongMetadata {
                    tier = .strongMetadata
                    relevance = max(relevance, 0.7 + 0.2 * auxiliary)
                }
            }
            if candidate.signals.queryAffinity >= SearchLearnedContext.exactAffinityFloor, tier > .strongMetadata {
                tier = .strongMetadata
                relevance = max(relevance, 0.6 + 0.3 * candidate.signals.queryAffinity)
            }
            if dropsUnsupportedLocal, Self.isLocalOnly(candidate),
               tier == .weak || (tier == .fuzzy && relevance < Self.unsupportedLocalFloor) { continue }
            let result = SearchRankedResult(
                candidate: candidate, tier: tier, relevance: SearchRelevanceScorer.clamp(relevance), boost: boost
            )
            entries.append(SearchRankingOrder.entry(result, title: field.titleNorm))
        }
        entries.sort(by: SearchRankingOrder.precedes)
        return entries.map(\.result)
    }

    static let unsupportedLocalFloor = 0.3

    private static func isLocalOnly(_ candidate: SearchCandidate) -> Bool {
        !candidate.sources.contains(.catalog) && !candidate.sources.contains(.radio)
    }

    private func listArtist(profile: SearchQueryProfile, fields: [SearchCandidateFields]) -> String? {
        guard let listKind = profile.listKind, let artist = profile.listArtist else { return nil }
        return fields.contains { $0.kind == listKind && $0.isCredited(to: artist) } ? artist : nil
    }

    private func evaluate(
        _ candidate: SearchCandidate, index: Int, fields: SearchCandidateFields, match: SearchRawExactMatch?,
        textual: SearchTextualMatch?, profile: SearchQueryProfile, resolution: SearchEntityResolution,
        auxiliary: Double, demotesPartials: Bool
    ) -> (SearchRelevanceTier, Double) {
        if let match {
            let exact = exactMatch.resolve(
                match, index: index, candidate: candidate, fields: fields, profile: profile, resolution: resolution,
                auxiliary: auxiliary
            )
            return (exact.tier, exact.relevance)
        }
        let semantic = SearchRelevanceScorer.semanticQuality(candidate)
        guard let textual else {
            if let semantic, semantic > 0 { return (.semantic, 0.8 * semantic + 0.2 * auxiliary) }
            return (.weak, 0.3 * auxiliary)
        }
        let support = resolution.corroboration.support(for: candidate, fields: fields)
        let kindFactor = fields.isCatalogPlaylist && !profile.wantsPlaylists ? 0.6 : 1
        if textual.tier == .fuzzy {
            let quality = textual.quality * kindFactor
            let lift = textual.isWholeName ? 0.15 * auxiliary + 0.35 * support : 0.1 * auxiliary
            let relevance = quality + (1 - quality) * lift
            return (.fuzzy, textual.isWholeName ? relevance : min(relevance, SearchRelevanceScorer.partialFuzzyCeiling))
        }
        if textual.isPartial, demotesPartials {
            let partial = min(0.5, textual.quality * kindFactor * 0.6 + 0.05 * auxiliary)
            let fuzzy = min(SearchRelevanceScorer.partialFuzzyCeiling, (textual.fallbackFuzzy ?? 0) * kindFactor)
            return (.fuzzy, max(partial, fuzzy))
        }
        let compatibility = exactMatch.isCompatible(fields, profile: profile, kind: resolution.kind)
            ? (resolution.kind == nil ? 0.5 : 1.0) : 0.0
        return (textual.tier, 0.7 * textual.quality * kindFactor + 0.1 * compatibility + 0.1 * support + 0.1 * auxiliary)
    }
}
