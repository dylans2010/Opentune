import Foundation
import os

/// How much autocomplete fan-out is allowed under the current memory pressure.
struct SearchFanOutBudget: Hashable, Sendable {
    /// Provider endpoints the autocomplete fan-out may hit concurrently.
    var providerFanOut: Int
    /// Upper bound on merged suggestions shown at once.
    var suggestionLimit: Int
    /// Speculative extra completions fetched beyond the visible limit.
    var speculativeCompletions: Int
    /// Suggestion texts retained for dedup/ghost-text scans.
    var retainedSuggestionTexts: Int

    static let standard = SearchFanOutBudget(
        providerFanOut: 3, suggestionLimit: 6, speculativeCompletions: 4, retainedSuggestionTexts: 200
    )
}

/// Smooths memory-pressure readings (0 = normal, 1 = warning, 2 = critical — the
/// same scale as `SearchWorkloadInputs.memoryPressure`) and scales the autocomplete
/// fan-out budget. Escalation is immediate; de-escalation needs several consecutive
/// calm readings so the budget does not flap between adjacent pressure levels.
final class SearchMemoryPressureBackoff: Sendable {
    private struct State {
        var level = 0
        var consecutiveCalmReadings = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Calm readings required before the effective level may drop.
    let readingsToRelax: Int

    init(readingsToRelax: Int = 3) {
        self.readingsToRelax = max(readingsToRelax, 1)
    }

    /// Effective backoff level, 0...2.
    var level: Int { state.withLock { $0.level } }

    /// Feed a raw pressure reading; returns the effective level after hysteresis.
    @discardableResult
    func update(memoryPressure raw: Int) -> Int {
        state.withLock { state in
            let pressure = min(max(raw, 0), 2)
            if pressure >= state.level {
                state.level = pressure
                state.consecutiveCalmReadings = 0
            } else {
                state.consecutiveCalmReadings += 1
                if state.consecutiveCalmReadings >= readingsToRelax {
                    state.level = pressure
                    state.consecutiveCalmReadings = 0
                }
            }
            return state.level
        }
    }

    /// Feed readings straight from the workload governor inputs.
    @discardableResult
    func update(inputs: SearchWorkloadInputs) -> Int {
        update(memoryPressure: inputs.memoryPressure)
    }

    func budget(base: SearchFanOutBudget = .standard) -> SearchFanOutBudget {
        Self.scaled(base, level: level)
    }

    static func scaled(_ base: SearchFanOutBudget, level: Int) -> SearchFanOutBudget {
        switch level {
        case ..<1:
            return base
        case 1:
            return SearchFanOutBudget(
                providerFanOut: max(base.providerFanOut - 1, 1),
                suggestionLimit: max(base.suggestionLimit - 2, 2),
                speculativeCompletions: max(base.speculativeCompletions / 2, 0),
                retainedSuggestionTexts: max(base.retainedSuggestionTexts / 2, 32)
            )
        default:
            return SearchFanOutBudget(
                providerFanOut: 1,
                suggestionLimit: max(base.suggestionLimit / 2, 1),
                speculativeCompletions: 0,
                retainedSuggestionTexts: max(base.retainedSuggestionTexts / 4, 16)
            )
        }
    }
}
