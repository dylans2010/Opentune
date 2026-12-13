import Foundation

/// Bonus/penalty when the entity kind agrees with the requested kind.
///
/// `query.typeHint` / `intent.targetKind` declare what the user asked
/// for; agreeing entities get a small lift, mismatched kinds a penalty,
/// and catalog playlists on a non-playlist query the steepest cut (the
/// classic unrequested-playlist offender).
enum SearchTypeAgreement {
    /// Multiplicative adjustment given the declared kind hint.
    static func factor(entity: SearchEntityKind, hint: SearchEntityKind?) -> Double {
        guard let hint else { return 1.0 }
        if entity == hint { return 1.15 }
        if entity == .playlist, hint != .playlist { return 0.5 }
        return 0.85
    }

    /// Applies the agreement factor to a ranked list's relevances.
    static func apply(to ranked: [SearchRankedResult], hint: SearchEntityKind?) -> [SearchRankedResult] {
        guard let hint else { return ranked }
        return ranked.map { result in
            var result = result
            result.relevance = SearchRelevanceScorer.clamp(
                result.relevance * factor(entity: result.entity.kind, hint: hint)
            )
            return result
        }
    }
}
