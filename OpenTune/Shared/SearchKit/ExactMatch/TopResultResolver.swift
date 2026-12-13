import Foundation

extension ExactMatchEngine {
    static let fuzzyTopResultThreshold = 0.8

    func topResult(
        from ranked: [SearchRankedResult], query: SearchAnalyzedQuery, intent: SearchIntent, category: SearchCategory,
        minimumTier: SearchRelevanceTier
    ) -> SearchRankedResult? {
        guard category == .all, !query.isEmpty, !ranked.isEmpty else { return nil }
        let learnedFloor = intent.listKind == nil ? SearchLearnedContext.confidentAffinity : SearchLearnedContext.exactAffinityFloor
        if !ranked.contains(where: { $0.tier <= .titleAndArtist }),
           let learned = ranked
               .filter({ $0.candidate.signals.queryAffinity >= learnedFloor && $0.tier <= .fuzzy })
               .max(by: { $0.candidate.signals.queryAffinity < $1.candidate.signals.queryAffinity }) {
            return learned
        }
        switch intent.kind {
        case .naturalLanguage, .genre, .mood, .releasePeriod:
            return nil
        default:
            break
        }
        if query.isNaturalLanguage, intent.targetKind == nil { return nil }
        let wantsPlaylists = query.typeHint == .playlist || intent.listKind == .playlist
        let isSemanticOnly = intent.usesSemanticSearch && intent.targetKind == nil
        var ceiling = min(minimumTier, .prefixOrToken)
        if isSemanticOnly { ceiling = min(ceiling, .exactName) }

        func isEligible(_ result: SearchRankedResult) -> Bool {
            guard result.entity.kind != .musicMetadata, result.tier <= ceiling else { return false }
            if let listKind = intent.listKind {
                return result.entity.kind == listKind ? result.tier == .verifiedEntity : result.tier <= .exactName
            }
            return true
        }

        func isUnrequestedPlaylist(_ result: SearchRankedResult) -> Bool {
            result.entity.kind == .playlist && result.entity.localPlaylist == nil && !wantsPlaylists
        }

        if let best = ranked.first(where: { isEligible($0) && !isUnrequestedPlaylist($0) }) {
            guard let target = intent.targetKind, best.entity.kind != target else { return best }
            let preferred = ranked.first {
                $0.tier == best.tier && $0.entity.kind == target && isEligible($0) && !isUnrequestedPlaylist($0)
            }
            return preferred ?? best
        }
        if let playlist = ranked.first(where: { isEligible($0) && $0.tier <= .exactName && $0.candidate.providerMarkedTop }) {
            return playlist
        }
        guard !isSemanticOnly, !ranked.contains(where: { $0.tier <= .strongMetadata }) else { return nil }
        let fuzzy = ranked.filter {
            $0.tier == .fuzzy && $0.relevance >= Self.fuzzyTopResultThreshold && $0.entity.kind != intent.listKind
                && !isUnrequestedPlaylist($0)
        }
        guard let best = fuzzy.first else { return nil }
        if let target = intent.targetKind, target != best.entity.kind,
           let preferred = fuzzy.first(where: { $0.entity.kind == target }),
           best.relevance - preferred.relevance < 0.02 {
            return preferred
        }
        return best
    }
}
