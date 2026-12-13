import Foundation

/// Which part of a results snapshot should be painted first.
struct SearchRenderPlan: Hashable, Sendable {
    /// Paint the top-result card before any section when it is trustworthy.
    var paintsTopResultFirst: Bool
    /// Sections worth painting in the first pass, in order.
    var immediateSections: [SearchSectionKind]
    /// Sections that can wait for the next frame.
    var deferredSections: [SearchSectionKind]
    /// Total preview rows the first pass is allowed to paint.
    var immediateRowBudget: Int
}

/// Early-result render hints: orders sections by how much trust and content they
/// carry, then fits them into a small first-pass row budget so a partial snapshot
/// can paint its best sections without waiting for the rest of the pipeline.
enum SearchRenderHints {
    /// Rows a section contributes to the first pass, matching the UI preview cap.
    static let previewRowCap = 3

    static func plan(for snapshot: SearchResultsSnapshot, immediateRowBudget: Int = 9) -> SearchRenderPlan {
        let budget = max(immediateRowBudget, previewRowCap)
        var immediate: [SearchSectionKind] = []
        var deferred: [SearchSectionKind] = []
        var remaining = budget
        for section in rankedSections(of: snapshot) {
            let rows = min(section.results.count, previewRowCap)
            if remaining >= rows || immediate.isEmpty {
                immediate.append(section.kind)
                remaining -= min(rows, remaining)
            } else {
                deferred.append(section.kind)
            }
        }
        return SearchRenderPlan(
            paintsTopResultFirst: snapshot.topResult.map { $0.tier <= .strongMetadata } ?? false,
            immediateSections: immediate,
            deferredSections: deferred,
            immediateRowBudget: budget
        )
    }

    /// Sections in paint order: better best-tier first, then more results, then a
    /// stable kind order for ties.
    static func rankedSections(of snapshot: SearchResultsSnapshot) -> [SearchSection] {
        snapshot.sections
            .filter { !$0.results.isEmpty }
            .sorted { lhs, rhs in
                let left = score(lhs)
                let right = score(rhs)
                return left == right ? tieRank(of: lhs.kind) < tieRank(of: rhs.kind) : left > right
            }
    }

    private static func score(_ section: SearchSection) -> Double {
        let bestTier = section.results.map(\.tier).min() ?? .weak
        let tierScore = Double(SearchRelevanceTier.weak.rawValue - bestTier.rawValue) * 10
        let countScore = min(Double(section.results.count), 20) * 0.5
        let kindBias: Double
        switch section.kind {
        case .songs: kindBias = 2
        case .artists, .albums: kindBias = 1
        case .playlists, .radio: kindBias = 0.5
        case .lyrics, .metadata: kindBias = 0
        }
        return tierScore + countScore + kindBias
    }

    private static func tieRank(of kind: SearchSectionKind) -> Int {
        switch kind {
        case .songs: return 0
        case .artists: return 1
        case .albums: return 2
        case .playlists: return 3
        case .radio: return 4
        case .lyrics: return 5
        case .metadata: return 6
        }
    }
}
