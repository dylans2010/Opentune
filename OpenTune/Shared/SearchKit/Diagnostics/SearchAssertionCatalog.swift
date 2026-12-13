import Foundation

enum SearchInvariantID: String, Hashable, Sendable {
    /// A section exists in the snapshot with zero results.
    case emptySection
    /// The same entity appears in more than one section.
    case duplicateEntity
    /// The top result is worse than the best section result.
    case topResultOrdering
    /// Phase does not agree with the snapshot's contents.
    case phaseMismatch
    /// Generation moved backwards.
    case generationRegression
    /// A stage recorded negative time.
    case negativeTiming
    /// Recorded stages account for more than the measured total.
    case accountedOverflow
    /// Results exist for an empty query string.
    case emptyQueryWithResults
    /// An active filter string is blank.
    case emptyFilter
}

struct SearchInvariantViolation: Hashable, Sendable {
    var id: SearchInvariantID
    var message: String
}

/// Catalog of debug-build invariants checked over result snapshots and timing
/// breakdowns. Pure functions — callers assert on an empty returned array.
enum SearchAssertionCatalog {
    static func check(_ snapshot: SearchResultsSnapshot, previousGeneration: UInt64? = nil) -> [SearchInvariantViolation] {
        var violations: [SearchInvariantViolation] = []
        var seenIDs = Set<String>()
        var bestSectionTier = SearchRelevanceTier.weak
        for section in snapshot.sections {
            if section.results.isEmpty {
                violations.append(SearchInvariantViolation(
                    id: .emptySection,
                    message: "section \(section.kind.rawValue) is present with no results"
                ))
            }
            for result in section.results {
                if !seenIDs.insert(result.entity.id).inserted {
                    violations.append(SearchInvariantViolation(
                        id: .duplicateEntity,
                        message: "entity \(result.entity.id) appears in more than one section"
                    ))
                }
                if result.tier < bestSectionTier { bestSectionTier = result.tier }
            }
        }
        if let top = snapshot.topResult, top.tier > bestSectionTier, !snapshot.sections.isEmpty {
            violations.append(SearchInvariantViolation(
                id: .topResultOrdering,
                message: "top result tier \(top.tier.rawValue) worse than best section tier \(bestSectionTier.rawValue)"
            ))
        }
        let blankQuery = snapshot.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !snapshot.isEmpty && blankQuery {
            violations.append(SearchInvariantViolation(
                id: .emptyQueryWithResults,
                message: "results present for an empty query"
            ))
        }
        if snapshot.phase == .idle && !snapshot.isEmpty {
            violations.append(SearchInvariantViolation(
                id: .phaseMismatch,
                message: "phase is idle while results are present"
            ))
        }
        if let previousGeneration, snapshot.generation < previousGeneration {
            violations.append(SearchInvariantViolation(
                id: .generationRegression,
                message: "generation \(snapshot.generation) regressed from \(previousGeneration)"
            ))
        }
        for filter in snapshot.activeFilters where filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            violations.append(SearchInvariantViolation(
                id: .emptyFilter,
                message: "an active filter string is blank"
            ))
        }
        return violations
    }

    static func check(_ breakdown: SearchQueryTimingBreakdown) -> [SearchInvariantViolation] {
        var violations: [SearchInvariantViolation] = []
        for timing in breakdown.stages where timing.milliseconds < 0 {
            violations.append(SearchInvariantViolation(
                id: .negativeTiming,
                message: "stage \(timing.stage.rawValue) recorded \(timing.milliseconds) ms"
            ))
        }
        if breakdown.totalMilliseconds > 0,
           breakdown.accountedMilliseconds > breakdown.totalMilliseconds * 1.05 {
            violations.append(SearchInvariantViolation(
                id: .accountedOverflow,
                message: "stages account for \(breakdown.accountedMilliseconds) ms of a \(breakdown.totalMilliseconds) ms total"
            ))
        }
        return violations
    }
}
