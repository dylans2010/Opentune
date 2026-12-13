import Foundation

/// Detects meaningful rank changes between two snapshots of one query.
///
/// A list that reshuffles on every keystroke feels broken. This type compares
/// old and new order and reports only moves larger than a threshold, plus
/// whether the top result changed. The stability guard uses that to decide
/// whether to animate or to keep the old order.
enum SKRRankChangeDetector {
    struct Move: Equatable, Sendable {
        var id: String
        var from: Int
        var to: Int
        var delta: Int
    }

    struct Report: Equatable, Sendable {
        var moves: [Move]
        var added: [String]
        var removed: [String]
        var topChanged: Bool

        var isMaterial: Bool {
            topChanged || moves.contains { abs($0.delta) >= 2 } || !added.isEmpty || !removed.isEmpty
        }
    }

    static func compare(previous: [String], current: [String]) -> Report {
        var previousIndex: [String: Int] = [:]
        for (index, id) in previous.enumerated() { previousIndex[id] = index + 1 }
        var currentIndex: [String: Int] = [:]
        for (index, id) in current.enumerated() { currentIndex[id] = index + 1 }

        var moves: [Move] = []
        for id in current {
            guard let from = previousIndex[id], let to = currentIndex[id] else { continue }
            if from != to { moves.append(Move(id: id, from: from, to: to, delta: from - to)) }
        }
        let added = current.filter { previousIndex[$0] == nil }
        let removed = previous.filter { currentIndex[$0] == nil }
        let topChanged = previous.first != current.first
        return Report(moves: moves, added: added, removed: removed, topChanged: topChanged)
    }

    /// Only the moves above a minimum size, ordered by size.
    static func significantMoves(_ report: Report, minimumDelta: Int = 2) -> [Move] {
        report.moves
            .filter { abs($0.delta) >= minimumDelta }
            .sorted { lhs, rhs in
                if abs(lhs.delta) != abs(rhs.delta) { return abs(lhs.delta) > abs(rhs.delta) }
                return lhs.id < rhs.id
            }
    }

    /// Summary line for the diagnostics log.
    static func summary(_ report: Report) -> String {
        "\(report.moves.count) moves, \(report.added.count) added, \(report.removed.count) removed"
    }
}
