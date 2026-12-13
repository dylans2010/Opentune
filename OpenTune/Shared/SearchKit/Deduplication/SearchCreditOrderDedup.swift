import Foundation

/// Featured-artist-aware dedup: collapses the same recording credited in
/// a different order ("A feat. B" vs "B & A").
///
/// `SearchRecordingIdentity` keys keep the primary credited artist; this
/// canonical key instead sorts ALL credited components (title-featured
/// artists included) so credit-order variants collapse into one entry.
struct SearchCreditOrderDedup: Sendable {
    init() {}

    /// Canonical credit key: sorted artist components + base title +
    /// version tags + duration bucket (±3 s) so different masters do not
    /// collapse. Nil for non-song entities.
    static func key(for entity: SearchEntity) -> String? {
        guard entity.kind == .song else { return nil }
        let signature = SearchVersionParser.signature(for: entity.title)
        let base = signature.baseTitle.isEmpty
            ? SearchText.normalizedKey(entity.title) : signature.baseTitle
        guard !base.isEmpty else { return nil }
        var artists = SearchText.artistComponents(entity.artistName)
        for featured in signature.featuredArtists where !artists.contains(featured) {
            artists.append(featured)
        }
        artists = artists.map { SearchScript.strippingArticle($0) }.sorted()
        guard !artists.isEmpty else { return nil }
        let durationBucket = entity.durationMs > 0
            ? entity.durationMs / SearchRecordingIdentity.durationToleranceMs : 0
        let tags = signature.tags.sorted().joined(separator: ",")
        return [base, artists.joined(separator: "|"), tags, String(durationBucket)]
            .joined(separator: "\u{1F}")
    }

    /// Collapses candidates sharing a canonical key, keeping the
    /// representative with the most corroborating sources and the
    /// strongest personal signals.
    func collapse(_ candidates: [SearchCandidate]) -> [SearchCandidate] {
        var order: [String] = []
        var byKey: [String: SearchCandidate] = [:]
        for candidate in candidates {
            guard let key = Self.key(for: candidate.entity) else {
                order.append(candidate.id)
                byKey[candidate.id] = candidate
                continue
            }
            if var existing = byKey[key] {
                existing.sources.formUnion(candidate.sources)
                if candidate.signals.playCount > existing.signals.playCount {
                    existing.signals = candidate.signals
                }
                if existing.providerRank == nil { existing.providerRank = candidate.providerRank }
                byKey[key] = existing
            } else {
                order.append(key)
                byKey[key] = candidate
            }
        }
        return order.compactMap { byKey[$0] }
    }
}
