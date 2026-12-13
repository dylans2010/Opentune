import Foundation

/// Half-life recency decay for personal listening signals.
///
/// `SearchPersonalSignals.lastPlayedAt` is the only timestamped signal a
/// candidate carries; this helper turns its age into a smooth (0, 1]
/// weight so a track played minutes ago outranks the same match last
/// heard months ago, without any hard cut-off.
enum SearchRecencyDecay {
    /// Default half-life: a song last heard ~14 days ago keeps ~half
    /// of its recency weight.
    static let defaultHalfLife: TimeInterval = 14 * 24 * 3600

    /// Decay weight in (0, 1]: 1.0 when the entity was just played.
    /// Candidates with no recorded play keep a neutral mid weight so the
    /// decay never wipes out an otherwise strong textual match.
    static func weight(lastPlayedAt: Date?, now: Date, halfLife: TimeInterval = defaultHalfLife) -> Double {
        guard let last = lastPlayedAt else { return 0.5 }
        let age = max(0, now.timeIntervalSince(last))
        return pow(0.5, age / max(halfLife, 1))
    }

    /// Rescales `boost` of every ranked result by its recency weight.
    /// Results never played keep their boost unchanged.
    static func apply(to ranked: [SearchRankedResult], now: Date, halfLife: TimeInterval = defaultHalfLife) -> [SearchRankedResult] {
        ranked.map { result in
            var result = result
            if result.candidate.signals.lastPlayedAt != nil {
                result.boost *= weight(
                    lastPlayedAt: result.candidate.signals.lastPlayedAt, now: now, halfLife: halfLife
                )
            }
            return result
        }
    }
}
