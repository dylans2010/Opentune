import Foundation

/// Consistency check between a semantic plan and a candidate's metadata.
///
/// A plan carries genre/mood/year constraints; this verifies an entity
/// actually satisfies them, rescuing candidates the metadata matcher
/// under-scored and flagging ones it over-scored.
enum SemanticPlanConsistency {
    /// Agreement score in [0, 1]: year range satisfied, genre token
    /// overlap, plus neutral credit when the plan has no constraints.
    static func agreement(plan: SemanticSearchPlan, entity: SearchEntity) -> Double {
        var checks = 0
        var passes = 0.0
        if let range = plan.yearRange {
            checks += 1
            if let year = entity.releaseYear, range.contains(year) { passes += 1 }
        }
        if !plan.genres.isEmpty {
            checks += 1
            let genre = SearchText.normalizedKey(entity.genre ?? "")
            let subtitle = SearchText.normalizedKey(entity.subtitle)
            let hits = plan.genres.filter { token in
                let key = SearchText.normalizedKey(token)
                guard !key.isEmpty else { return false }
                return (!genre.isEmpty && genre.contains(key))
                    || (!subtitle.isEmpty && subtitle.contains(key))
            }
            passes += Double(hits.count) / Double(plan.genres.count)
        }
        if !plan.moods.isEmpty {
            checks += 1
            let subtitle = SearchText.normalizedKey(entity.subtitle)
            let hits = plan.moods.filter { token in
                let key = SearchText.normalizedKey(token)
                return !key.isEmpty && !subtitle.isEmpty && subtitle.contains(key)
            }
            passes += Double(hits.count) / Double(plan.moods.count)
        }
        guard checks > 0 else { return 0.5 }
        return passes / Double(checks)
    }
}
