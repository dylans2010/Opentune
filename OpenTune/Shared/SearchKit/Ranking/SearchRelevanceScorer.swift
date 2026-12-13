import Foundation
import OpenTuneCore

struct SearchTextualMatch: Hashable, Sendable {
    var tier: SearchRelevanceTier
    var quality: Double
    var isPartial = false
    var isWholeName = false
    var fallbackFuzzy: Double?
}

struct SearchRelevanceScorer: Sendable {
    static let wholeNameFuzzyThreshold = 0.8
    static let partialFuzzyCeiling = 0.78

    private let fuzzy = SearchFuzzyMatcher()
    private let exactMatch = ExactMatchEngine()

    init() {}

    func textualMatch(_ fields: SearchCandidateFields, profile: SearchQueryProfile) -> SearchTextualMatch? {
        let count = profile.tokens.count
        guard count > 0 else { return nil }
        var inTitle = 0
        var inArtist = 0
        var inAlbum = 0
        var missing: [String] = []
        for token in profile.tokens {
            if fields.titleTokenSet.contains(token) {
                inTitle += 1
            } else if fields.artistTokens.contains(token) {
                inArtist += 1
            } else if fields.albumTokens.contains(token) {
                inAlbum += 1
            } else {
                missing.append(token)
            }
        }
        let total = Double(count)
        let covered = inTitle + inArtist + inAlbum
        let titleShare = Double(inTitle) / total
        let titleStartsWithQuery = fields.titleNorm.hasPrefix(profile.normalized + " ")
        if covered == count, inTitle == 0, fields.isCredited(to: profile.normalized) {
            return SearchTextualMatch(tier: .strongMetadata, quality: 0.8)
        }
        if covered == count, inTitle == 0 {
            let quality = 0.35 + 0.25 * Double(inArtist) / total
            return SearchTextualMatch(tier: .prefixOrToken, quality: quality)
        }
        if covered == count {
            let tightness: Double
            if inTitle > 0 {
                tightness = min(1, Double(inTitle) / Double(max(fields.titleTokens.count, 1)))
            } else {
                tightness = 0.5 * min(1, Double(inArtist + inAlbum) / Double(max(fields.artistTokens.count + fields.albumTokens.count, 1)))
            }
            var quality = 0.4 * titleShare + 0.2 * Double(inArtist) / total + 0.1 * Double(inAlbum) / total + 0.3 * tightness
            if titleStartsWithQuery { quality += 0.1 }
            return SearchTextualMatch(tier: .strongMetadata, quality: min(1, quality))
        }
        if fields.hasVersionTags,
           exactMatch.titleAndArtistMatch(fields, profile: profile, allowsVersionTags: true) != nil {
            return SearchTextualMatch(tier: .strongMetadata, quality: 0.85)
        }
        if let title = profile.titleText, fields.titleNorm.hasPrefix(title + " ") {
            let artistMatches = profile.artistText.map(fields.hasArtist) ?? false
            let albumMatches = profile.artistText.map { !fields.albumNorm.isEmpty && fields.albumNorm == $0 } ?? false
            if artistMatches || albumMatches {
                return SearchTextualMatch(tier: .strongMetadata, quality: 0.8)
            }
        }
        var best = 0.0
        if fields.titleNorm.hasPrefix(profile.normalized) {
            best = 0.6 + 0.4 * ratio(profile.normalized, fields.titleNorm)
        } else if !profile.compact.isEmpty, fields.titleCompact.hasPrefix(profile.compact) {
            best = 0.55 + 0.35 * ratio(profile.compact, fields.titleCompact)
        }
        if missing.count == 1, let last = profile.tokens.last, missing[0] == last, hasTokenPrefix(last, in: fields) {
            best = max(best, 0.5 + 0.3 * (Double(inTitle) + 0.5) / total)
        }
        if best == 0, fields.artistKeys.contains(where: { $0.hasPrefix(profile.normalized) }) {
            best = 0.4
        }
        if best > 0 { return SearchTextualMatch(tier: .prefixOrToken, quality: min(1, best)) }
        let fuzzyResult = count < 3 || covered > 0 ? fuzzyMatch(fields, profile: profile) : nil
        if let fuzzyResult, fuzzyResult.isWholeName { return fuzzyResult }
        if count >= 2, covered * 2 >= count {
            let quality = 0.45 * Double(covered) / total + 0.1 * titleShare
            return SearchTextualMatch(
                tier: .prefixOrToken, quality: min(1, quality), isPartial: true, fallbackFuzzy: fuzzyResult?.quality
            )
        }
        return fuzzyResult
    }

    private func fuzzyMatch(_ fields: SearchCandidateFields, profile: SearchQueryProfile) -> SearchTextualMatch? {
        var titleFields = [fields.titleNorm]
        if fields.baseTitle != fields.titleNorm { titleFields.append(fields.baseTitle) }
        var best = fuzzy.score(profile.fuzzy, candidateFields: titleFields) ?? 0
        let sameShape = fields.titleTokens.count == profile.tokens.count
            || fields.baseTitleTokenCount == profile.tokens.count
        if best >= Self.wholeNameFuzzyThreshold, sameShape || best >= SearchFuzzyMatcher.collapsedScore {
            return SearchTextualMatch(tier: .fuzzy, quality: min(1, best), isWholeName: true)
        }
        if !fields.artistComponents.isEmpty {
            if let artist = fuzzy.score(profile.fuzzy, candidateFields: fields.artistComponents) {
                best = max(best, artist * 0.85)
            }
            if profile.tokens.count > 1, let whole = fields.artistComponents.first {
                let combined = [fields.baseTitle + " " + whole, whole + " " + fields.baseTitle]
                if let value = fuzzy.score(profile.fuzzy, candidateFields: combined) {
                    best = max(best, value * 0.95)
                }
            }
        }
        if !fields.albumNorm.isEmpty, let album = fuzzy.score(profile.fuzzy, field: fields.albumNorm) {
            best = max(best, album * 0.75)
        }
        return best > 0 ? SearchTextualMatch(tier: .fuzzy, quality: min(Self.partialFuzzyCeiling, best)) : nil
    }

    private func ratio(_ shorter: String, _ longer: String) -> Double {
        let length = longer.unicodeScalars.count
        return length == 0 ? 0 : min(1, Double(shorter.unicodeScalars.count) / Double(length))
    }

    private func hasTokenPrefix(_ prefix: String, in fields: SearchCandidateFields) -> Bool {
        fields.titleTokens.contains { $0.hasPrefix(prefix) }
            || fields.artistTokens.contains { $0.hasPrefix(prefix) }
            || fields.albumTokens.contains { $0.hasPrefix(prefix) }
    }

    func quotedPhraseMatch(_ candidate: SearchCandidate, fields: SearchCandidateFields, profile: SearchQueryProfile) -> (contained: Bool, inMetadata: Bool) {
        var lyricTokens: [String]?
        var artistTokens: [String]?
        var albumTokens: [String]?
        var allInMetadata = true
        for phrase in profile.quotedPhrases {
            if SearchText.containsTokenSequence(phrase, in: fields.titleTokens) { continue }
            let artist = artistTokens ?? SearchText.tokens(candidate.entity.artistName)
            artistTokens = artist
            if SearchText.containsTokenSequence(phrase, in: artist) { continue }
            let album = albumTokens ?? SearchText.tokens(candidate.entity.albumName ?? "")
            albumTokens = album
            if SearchText.containsTokenSequence(phrase, in: album) { continue }
            allInMetadata = false
            let lyric = lyricTokens ?? SearchText.tokens(candidate.lyricSnippet ?? "")
            lyricTokens = lyric
            if SearchText.containsTokenSequence(phrase, in: lyric) { continue }
            return (false, false)
        }
        return (true, allInMetadata)
    }

    static func semanticQuality(_ candidate: SearchCandidate) -> Double? {
        switch (candidate.semanticScore, candidate.lyricMatchQuality) {
        case let (semantic?, lyric?): return clamp(max(semantic, lyric))
        case let (semantic?, nil): return clamp(semantic)
        case let (nil, lyric?): return clamp(lyric)
        case (nil, nil): return nil
        }
    }

    static func auxiliary(_ candidate: SearchCandidate, fields: SearchCandidateFields, profile: SearchQueryProfile) -> Double {
        let script: Double
        if fields.isLatin == profile.isLatin {
            script = 1
        } else if fields.latinizedTitle != nil || profile.latinized != nil {
            script = 0.7
        } else {
            script = 0.4
        }
        let identity = SearchCorroboration.hasIdentity(candidate.entity) ? 1.0 : 0.0
        return 0.3 * completeness(candidate.entity) + 0.3 * reliability(candidate) + 0.15 * script + 0.15 * identity
            + 0.1 * (semanticQuality(candidate) ?? 0)
    }

    static func completeness(_ entity: SearchEntity) -> Double {
        let hasArtwork = !(entity.artworkURL ?? "").isEmpty
        let hasYear = entity.releaseYear != nil
        switch entity.kind {
        case .song:
            let present = [hasArtwork, entity.durationMs > 0, !(entity.albumName ?? "").isEmpty, hasYear]
            return Double(present.filter { $0 }.count) / 4
        case .album:
            let present = [hasArtwork, !entity.artistName.isEmpty, hasYear]
            return Double(present.filter { $0 }.count) / 3
        case .artist:
            return hasArtwork ? 1 : 0.5
        case .musicMetadata:
            return entity.subtitle.isEmpty ? 0.3 : 0.55
        case .playlist, .radioStation:
            return (hasArtwork ? 0.6 : 0) + (entity.subtitle.isEmpty ? 0 : 0.4)
        }
    }

    static func reliability(_ candidate: SearchCandidate) -> Double {
        var best = 0.0
        for source in candidate.sources {
            let weight: Double
            switch source {
            case .library, .downloads: weight = 1
            case .catalog: weight = 0.95
            case .localIndex: weight = 0.7
            case .radio: weight = 0.6
            case .lyrics: weight = clamp(candidate.lyricMatchQuality ?? 0.5)
            case .semantic: weight = clamp(candidate.semanticScore ?? 0.5)
            case .musicBrainz: weight = 0.45
            }
            best = max(best, weight)
        }
        return best
    }

    static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }
}
