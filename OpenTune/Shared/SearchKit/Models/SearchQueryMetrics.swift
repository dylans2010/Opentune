import Foundation

/// The measurable stages of one search execution, in pipeline order.
enum SearchStage: String, Codable, Hashable, Sendable, CaseIterable {
    case parse
    case indexLookup
    case exactMatch
    case providerFetch
    case deduplication
    case ranking
    case assembly
    case render
}

/// One stage's contribution to a query's total wall-clock time.
struct SearchStageTiming: Codable, Hashable, Sendable {
    var stage: SearchStage
    var milliseconds: Double
    /// Fraction of the total time this stage accounts for (0...1).
    var share: Double
}

/// A per-query timing breakdown: how long the whole search took and how that
/// time was distributed across pipeline stages.
struct SearchQueryTimingBreakdown: Codable, Hashable, Sendable {
    var totalMilliseconds: Double
    var stageMilliseconds: [SearchStage: Double]
    /// Stages in the order they were first observed, when known.
    var observedOrder: [SearchStage]

    init(totalMilliseconds: Double, stageMilliseconds: [SearchStage: Double], observedOrder: [SearchStage] = []) {
        self.totalMilliseconds = totalMilliseconds
        self.stageMilliseconds = stageMilliseconds
        self.observedOrder = observedOrder
    }

    static let zero = SearchQueryTimingBreakdown(totalMilliseconds: 0, stageMilliseconds: [:])

    func milliseconds(for stage: SearchStage) -> Double {
        stageMilliseconds[stage] ?? 0
    }

    /// Recorded stages in observation order (falling back to declaration order)
    /// with each stage's share of the total.
    var stages: [SearchStageTiming] {
        let total = max(totalMilliseconds, .ulpOfOne)
        let order = observedOrder.isEmpty
            ? SearchStage.allCases.filter { stageMilliseconds[$0] != nil }
            : observedOrder
        return order.map {
            let ms = stageMilliseconds[$0] ?? 0
            return SearchStageTiming(stage: $0, milliseconds: ms, share: ms / total)
        }
    }

    /// The stage that consumed the most time, if any was recorded.
    var dominant: SearchStage? {
        stageMilliseconds.max { $0.value < $1.value }?.key
    }

    /// Sum of all recorded stage durations.
    var accountedMilliseconds: Double {
        stageMilliseconds.values.reduce(0, +)
    }

    /// Fraction of the total spent outside recorded stages (dispatch, scheduling).
    var unaccountedShare: Double {
        guard totalMilliseconds > 0 else { return 0 }
        return max(0, 1 - accountedMilliseconds / totalMilliseconds)
    }

    /// Share of the total spent on fully local stages — anything but `providerFetch`.
    var localShare: Double {
        guard totalMilliseconds > 0 else { return 0 }
        let local = stageMilliseconds.reduce(0) { $0 + ($1.key == .providerFetch ? 0 : $1.value) }
        return min(max(local / totalMilliseconds, 0), 1)
    }
}
