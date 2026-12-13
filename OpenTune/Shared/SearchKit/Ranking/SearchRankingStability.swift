import Foundation

enum SearchRankingOrder {
    static let relevanceWeight = 0.85
    static let boostWeight = 0.10
    static let providerWeight = 0.05
    static let stabilityEpsilon = 0.005
    static let providerRankHorizon = 20.0

    struct Entry: Sendable {
        var result: SearchRankedResult
        var score: Double
        var kindOrder: Int
        var title: String
    }

    static func kindOrder(_ kind: SearchEntityKind) -> Int {
        switch kind {
        case .song: return 0
        case .artist: return 1
        case .album: return 2
        case .playlist: return 3
        case .radioStation: return 4
        case .musicMetadata: return 5
        }
    }

    static func providerSignal(_ candidate: SearchCandidate) -> Double {
        if candidate.providerMarkedTop { return 1 }
        guard let rank = candidate.providerRank else { return 0 }
        return max(0, 1 - Double(max(rank, 0)) / providerRankHorizon) * 0.8
    }

    static func score(_ result: SearchRankedResult) -> Double {
        min(1, max(0, result.relevance)) * relevanceWeight
            + min(1, max(0, result.boost)) * boostWeight
            + providerSignal(result.candidate) * providerWeight
    }

    static func entry(_ result: SearchRankedResult, title: String) -> Entry {
        Entry(result: result, score: score(result), kindOrder: kindOrder(result.entity.kind), title: title)
    }

    static func precedes(_ lhs: Entry, _ rhs: Entry) -> Bool {
        if lhs.result.tier != rhs.result.tier { return lhs.result.tier < rhs.result.tier }
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.kindOrder != rhs.kindOrder { return lhs.kindOrder < rhs.kindOrder }
        if lhs.title != rhs.title { return lhs.title < rhs.title }
        return lhs.result.id < rhs.result.id
    }
}

extension SearchRankingEngine {
    func stabilized(_ next: [SearchRankedResult], against previous: [SearchRankedResult]) -> [SearchRankedResult] {
        guard next.count > 1, !previous.isEmpty else { return next }
        var prior: [String: (index: Int, tier: SearchRelevanceTier)] = [:]
        prior.reserveCapacity(previous.count)
        for (index, result) in previous.enumerated() where prior[result.id] == nil {
            prior[result.id] = (index, result.tier)
        }
        var output = next
        var start = 0
        while start < next.count {
            let tier = next[start].tier
            let anchor = SearchRankingOrder.score(next[start])
            var end = start + 1
            while end < next.count, next[end].tier == tier,
                  abs(anchor - SearchRankingOrder.score(next[end])) < SearchRankingOrder.stabilityEpsilon {
                end += 1
            }
            if end - start > 1 {
                var slots: [Int] = []
                var known: [(previousIndex: Int, result: SearchRankedResult)] = []
                for position in start..<end {
                    guard let earlier = prior[next[position].id], earlier.tier == tier else { continue }
                    slots.append(position)
                    known.append((earlier.index, next[position]))
                }
                if known.count > 1 {
                    known.sort { $0.previousIndex < $1.previousIndex }
                    for (slot, item) in zip(slots, known) { output[slot] = item.result }
                }
            }
            start = end
        }
        return output
    }
}
