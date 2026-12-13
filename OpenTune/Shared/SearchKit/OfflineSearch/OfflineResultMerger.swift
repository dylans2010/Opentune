import Foundation
import OpenTuneCore

/// Ordering and confidence policy for merging offline candidate groups.
/// Offline results carry no remote corroboration, so ranking leans entirely
/// on local signals: downloaded beats library beats index-only, and a like or
/// a play history lifts a candidate inside its group.
struct OfflineResultMerger: Sendable {
    /// Per-source base confidence — the ceiling a candidate from that source
    /// can reach before personal signals are added.
    static let sourceBase: [SearchSourceID: Double] = [
        .downloads: 0.95,
        .library: 0.8,
        .localIndex: 0.55,
        .lyrics: 0.5,
        .semantic: 0.45,
        .catalog: 0.2,
        .radio: 0.1,
        .musicBrainz: 0.1,
    ]

    var limit: Int
    var includeRemoteCached: Bool

    init(limit: Int, includeRemoteCached: Bool = false) {
        self.limit = max(0, limit)
        self.includeRemoteCached = includeRemoteCached
    }

    /// Confidence in [0, 1] for a candidate that survived offline: the source
    /// base plus personal signals, saturating at 1.
    func confidence(of candidate: SearchCandidate) -> Double {
        let base = candidate.sources.map { Self.sourceBase[$0] ?? 0.2 }.max() ?? 0.2
        var boost = 0.0
        let signals = candidate.signals
        if signals.isDownloaded { boost += 0.05 }
        if signals.isLiked { boost += 0.03 }
        boost += min(0.05, Double(signals.playCount) * 0.005)
        if let snippet = candidate.lyricMatchQuality { boost += snippet * 0.05 }
        return min(1, base + boost)
    }

    /// Merges provider-tagged groups into one ordered list, deduplicating by
    /// entity id and ordering by confidence then stable input order.
    func merge(_ groups: [(source: SearchSourceID, candidates: [SearchCandidate])]) -> [SearchCandidate] {
        var ordered: [(candidate: SearchCandidate, confidence: Double, order: Int)] = []
        var positions: [String: Int] = [:]
        let merger = SearchCandidateMerger()
        for (source, candidates) in groups {
            guard includeRemoteCached || !Self.remoteSources.contains(source) else { continue }
            for candidate in candidates {
                var tagged = candidate
                tagged.sources.insert(source)
                if let position = positions[tagged.id] {
                    let merged = merger.merge(ordered[position].candidate, tagged)
                    ordered[position] = (
                        merged,
                        max(ordered[position].confidence, confidence(of: merged)),
                        ordered[position].order
                    )
                } else {
                    positions[tagged.id] = ordered.count
                    ordered.append((tagged, confidence(of: tagged), ordered.count))
                }
            }
        }
        return ordered
            .sorted { lhs, rhs in
                lhs.confidence != rhs.confidence ? lhs.confidence > rhs.confidence : lhs.order < rhs.order
            }
            .prefix(limit)
            .map { $0.candidate }
    }

    private static let remoteSources: Set<SearchSourceID> = [.catalog, .radio, .musicBrainz]
}
