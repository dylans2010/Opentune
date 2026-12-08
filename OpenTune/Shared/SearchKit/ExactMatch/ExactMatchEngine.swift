import Foundation
import OpenTuneCore

struct ExactMatchEngine: Sendable {
    static let incompatibleKindFactor = 0.75
    static let intentEvidenceBonus = 1.0

    init() {}

    func evaluate(_ candidate: SearchCandidate, query: SearchAnalyzedQuery, intent: SearchIntent) -> SearchExactMatch? {
        let profile = SearchQueryProfile(query: query, intent: intent)
        let fields = SearchCandidateFields(entity: candidate.entity)
        guard let raw = rawMatch(fields, profile: profile) else { return nil }
        var declared = declaredKind(profile: profile, intent: intent, category: .all)
        if declared == .playlist, fields.isCatalogPlaylist, !profile.wantsPlaylists { declared = nil }
        let resolution = SearchEntityResolution(
            kind: declared, corroboration: SearchCorroboration(), verifiedIndex: nil, isExclusive: false
        )
        let auxiliary = SearchRelevanceScorer.auxiliary(candidate, fields: fields, profile: profile)
        return resolve(
            raw, index: 0, candidate: candidate, fields: fields, profile: profile, resolution: resolution,
            auxiliary: auxiliary
        )
    }

    func rawMatch(_ fields: SearchCandidateFields, profile: SearchQueryProfile) -> SearchRawExactMatch? {
        let name = nameMatch(fields, profile: profile)
        let pair = titleAndArtistMatch(fields, profile: profile, allowsVersionTags: false)
        guard name != nil || pair != nil else { return nil }
        return SearchRawExactMatch(name: name, titleAndArtist: pair)
    }

    func nameMatch(_ fields: SearchCandidateFields, profile: SearchQueryProfile) -> SearchNameMatchLevel? {
        if !fields.titleExact.isEmpty, profile.exactKeys.contains(fields.titleExact) { return .exact }
        guard !fields.titleNorm.isEmpty, !profile.normalized.isEmpty else { return nil }
        if fields.titleNorm == profile.normalized || fields.titleNorm == profile.fullNormalized { return .normalized }
        if !fields.hasVersionTags, fields.baseTitle == profile.normalized { return .baseTitle }
        if fields.titleCompact == profile.compact { return .compact }
        if fields.kind == .artist, fields.titleTokens.count > 1 || profile.tokens.count > 1,
           SearchScript.strippingArticle(fields.titleNorm) == SearchScript.strippingArticle(profile.normalized) {
            return .article
        }
        if let latinized = fields.latinizedTitle, latinized == profile.normalized { return .latinized }
        if let latinized = profile.latinized, latinized == fields.titleNorm { return .latinized }
        return nil
    }

    func titleAndArtistMatch(
        _ fields: SearchCandidateFields, profile: SearchQueryProfile, allowsVersionTags: Bool
    ) -> Double? {
        guard fields.kind == .song || fields.kind == .album, !fields.artistKeys.isEmpty, !fields.titleNorm.isEmpty else {
            return nil
        }
        let usesBase = (allowsVersionTags || !fields.hasVersionTags) && fields.baseTitle != fields.titleNorm
            && !fields.baseTitle.isEmpty
        if let title = profile.titleText, let artist = profile.artistText, fields.hasArtist(artist) {
            if fields.titleNorm == title { return 1 }
            if usesBase, fields.baseTitle == title { return 0.93 }
        }
        let count = profile.tokens.count
        guard !profile.prefixes.isEmpty else { return nil }
        if splitMatches(title: fields.titleNorm, tokenCount: fields.titleTokens.count, fields: fields, profile: profile, count: count) {
            return 0.97
        }
        if usesBase,
           splitMatches(title: fields.baseTitle, tokenCount: fields.baseTitleTokenCount, fields: fields, profile: profile, count: count) {
            return 0.9
        }
        return nil
    }

    private func splitMatches(
        title: String, tokenCount: Int, fields: SearchCandidateFields, profile: SearchQueryProfile, count: Int
    ) -> Bool {
        guard tokenCount > 0, tokenCount < count else { return false }
        if profile.prefixes[tokenCount] == title, fields.hasArtist(profile.suffixes[tokenCount]) { return true }
        let start = count - tokenCount
        return profile.suffixes[start] == title && fields.hasArtist(profile.prefixes[start])
    }

    func declaredKind(profile: SearchQueryProfile, intent: SearchIntent, category: SearchCategory) -> SearchEntityKind? {
        if let kind = category.entityKind { return kind }
        if let listKind = profile.listKind, listKind != .artist, profile.listArtist != nil { return .artist }
        if let target = intent.targetKind { return target }
        return profile.typeHint
    }

    func isCompatible(_ fields: SearchCandidateFields, profile: SearchQueryProfile, kind: SearchEntityKind?) -> Bool {
        if fields.isCatalogPlaylist, !profile.wantsPlaylists { return false }
        return kind.map { $0 == fields.kind } ?? true
    }

    private func canVerify(
        _ raw: SearchRawExactMatch, candidate: SearchCandidate, fields: SearchCandidateFields,
        profile: SearchQueryProfile, corroboration: SearchCorroboration
    ) -> Bool {
        guard raw.name != nil, SearchCorroboration.hasIdentity(candidate.entity) else { return false }
        if fields.isCatalogPlaylist, !profile.wantsPlaylists { return false }
        return corroboration.isCorroborated(candidate, fields: fields)
    }

    func resolution(
        candidates: [SearchCandidate], fields: [SearchCandidateFields], matches: [SearchRawExactMatch?],
        profile: SearchQueryProfile, intent: SearchIntent, category: SearchCategory, corroboration: SearchCorroboration
    ) -> SearchEntityResolution {
        var declared = declaredKind(profile: profile, intent: intent, category: category)
        if declared == .playlist, !profile.wantsPlaylists {
            let hasLocalMatch = candidates.indices.contains {
                matches[$0]?.name != nil && fields[$0].kind == .playlist && !fields[$0].isCatalogPlaylist
            }
            if !hasLocalMatch { declared = nil }
        }
        let isExplicit = declared != nil && (category.entityKind != nil || profile.listKind != nil || declared == profile.typeHint)
        var kind = declared
        if !isExplicit {
            var bestLevel = Int.max
            var bestEvidence = -1.0
            var bestOrder = Int.max
            for index in candidates.indices {
                guard let raw = matches[index] else { continue }
                let candidate = candidates[index]
                let field = fields[index]
                if field.isCatalogPlaylist, !profile.wantsPlaylists { continue }
                let level: Int
                if canVerify(raw, candidate: candidate, fields: field, profile: profile, corroboration: corroboration) {
                    level = 0
                } else if raw.titleAndArtist != nil {
                    level = 1
                } else {
                    level = 2
                }
                let evidence = corroboration.evidence(for: candidate, fields: field)
                    + (candidate.entity.kind == declared ? Self.intentEvidenceBonus : 0)
                let order = SearchRankingOrder.kindOrder(candidate.entity.kind)
                let wins = level != bestLevel ? level < bestLevel
                    : (evidence != bestEvidence ? evidence > bestEvidence : order < bestOrder)
                if wins {
                    kind = candidate.entity.kind
                    bestLevel = level
                    bestEvidence = evidence
                    bestOrder = order
                }
            }
        }
        var verifiedIndex: Int?
        var best: (works: Int, evidence: Double, rank: Int, id: String)?
        for index in candidates.indices {
            guard let raw = matches[index] else { continue }
            let candidate = candidates[index]
            let field = fields[index]
            guard isCompatible(field, profile: profile, kind: kind),
                  canVerify(raw, candidate: candidate, fields: field, profile: profile, corroboration: corroboration)
            else { continue }
            let entry = (
                works: corroboration.worksByIdentifier(for: candidate),
                evidence: corroboration.evidence(for: candidate, fields: field),
                rank: candidate.providerRank ?? Int.max,
                id: candidate.id
            )
            let wins: Bool
            if let best {
                if entry.works != best.works {
                    wins = entry.works > best.works
                } else if entry.evidence != best.evidence {
                    wins = entry.evidence > best.evidence
                } else if entry.rank != best.rank {
                    wins = entry.rank < best.rank
                } else {
                    wins = entry.id < best.id
                }
            } else {
                wins = true
            }
            if wins {
                best = entry
                verifiedIndex = index
            }
        }
        return SearchEntityResolution(kind: kind, corroboration: corroboration, verifiedIndex: verifiedIndex, isExclusive: true)
    }

    func resolve(
        _ raw: SearchRawExactMatch, index: Int, candidate: SearchCandidate, fields: SearchCandidateFields,
        profile: SearchQueryProfile, resolution: SearchEntityResolution, auxiliary: Double
    ) -> SearchExactMatch {
        let compatible = isCompatible(fields, profile: profile, kind: resolution.kind)
        let support = resolution.corroboration.support(for: candidate, fields: fields)
        let tier: SearchRelevanceTier
        let matchQuality: Double
        var isVerified = false
        let mayVerify = resolution.isExclusive
            ? resolution.verifiedIndex == index
            : compatible && canVerify(
                raw, candidate: candidate, fields: fields, profile: profile, corroboration: resolution.corroboration
            )
        if let name = raw.name, mayVerify {
            tier = .verifiedEntity
            matchQuality = name.quality
            isVerified = true
        } else if let pair = raw.titleAndArtist {
            tier = .titleAndArtist
            matchQuality = pair
        } else {
            tier = .exactName
            matchQuality = raw.name?.quality ?? 0
        }
        let quality = min(1, max(0, matchQuality * 0.6 + support * 0.25 + auxiliary * 0.15))
        let relevance = compatible ? quality : quality * Self.incompatibleKindFactor
        return SearchExactMatch(tier: tier, relevance: relevance, isIdentityVerified: isVerified)
    }
}
