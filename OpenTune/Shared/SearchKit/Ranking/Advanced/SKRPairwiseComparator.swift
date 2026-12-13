import Foundation

/// Total ordering for ranked items as a reusable comparator value.
///
/// A comparator carried as a value lets the assembler sort, binary-search and
/// merge with the same rules. Swift's `sorted(by:)` requires a strict weak
/// order; the comparator always ends on the id, so it can never return "equal"
/// for two distinct items.
struct SKRPairwiseComparator: Sendable {
    struct Item: Equatable, Sendable {
        var id: String
        var score: Double
        /// Ascending order (lower is better), e.g. tier index.
        var ascendingKey: Int = 0
        /// Descending order (higher is better), e.g. affinity.
        var descendingKey: Double = 0
    }

    var scoreWeight: Double = 1
    var affinityWeight: Double = 0.05
    var prefersEarlierID: Bool = true

    func ranksBefore(_ lhs: Item, _ rhs: Item) -> Bool {
        let left = lhs.score + lhs.descendingKey * affinityWeight
        let right = rhs.score + rhs.descendingKey * affinityWeight
        if abs(left - right) > 1e-9 { return left > right }
        if lhs.ascendingKey != rhs.ascendingKey { return lhs.ascendingKey < rhs.ascendingKey }
        return prefersEarlierID ? lhs.id < rhs.id : lhs.id > rhs.id
    }

    func sorted(_ items: [Item]) -> [Item] {
        items.sorted(by: ranksBefore)
    }

    /// Position of an item in the ordering, 1-based, or nil when absent.
    func position(of id: String, in items: [Item]) -> Int? {
        sorted(items).firstIndex { $0.id == id }.map { $0 + 1 }
    }

    /// Verifies the comparator is a strict weak order on a sample. Used by the
    /// diagnostics assertion catalog.
    func isConsistent(on sample: [Item]) -> Bool {
        let ordered = sorted(sample)
        for i in ordered.indices {
            for j in ordered.indices where i < j {
                if ranksBefore(ordered[j], ordered[i]) { return false }
                if ordered[i].id == ordered[j].id && i != j { return false }
            }
        }
        return true
    }
}
