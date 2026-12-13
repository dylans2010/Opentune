import Foundation

/// Interleaves two or more ranked lists into one, round-robin by rank.
///
/// Useful for A/B comparison and for blending local results with remote ones
/// without letting either provider own the head of the list. Items already
/// emitted are skipped, so an id in both lists appears once, at its best
/// position.
enum SKRListInterleaver {
    enum Mode: Sendable {
        /// One item from each list, in turn, at the same rank.
        case roundRobin
        /// The list whose head scores higher goes first at each rank.
        case competitive
    }

    static func interleave(_ lists: [[String]], mode: Mode = .roundRobin) -> [String] {
        guard !lists.isEmpty else { return [] }
        var emitted = Set<String>()
        var output: [String] = []
        let depth = lists.map(\.count).max() ?? 0
        for rank in 0..<depth {
            let heads = lists.indices.compactMap { index -> String? in
                guard rank < lists[index].count else { return nil }
                let id = lists[index][rank]
                return emitted.contains(id) ? nil : id
            }
            let ordered = mode == .roundRobin ? heads : heads.sorted()
            for id in ordered where emitted.insert(id).inserted {
                output.append(id)
            }
        }
        return output
    }

    /// Balanced interleave that caps how many consecutive items may come from
    /// one list — keeps a dominant provider from blocking the other.
    static func interleave(_ lists: [[String]], maxRun: Int) -> [String] {
        guard maxRun > 0 else { return interleave(lists) }
        var queues = lists.map { Array($0) }
        var emitted = Set<String>()
        var output: [String] = []
        var runIndex = 0
        var runLength = 0
        var progress = true
        while progress {
            progress = false
            for offset in queues.indices {
                let index = (runIndex + offset) % queues.count
                guard !queues[index].isEmpty else { continue }
                guard !(index == runIndex && runLength >= maxRun) else { continue }
                let id = queues[index].removeFirst()
                progress = true
                runLength = index == runIndex ? runLength + 1 : 1
                runIndex = index
                if emitted.insert(id).inserted { output.append(id) }
                break
            }
        }
        return output
    }
}
