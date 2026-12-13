import Foundation

/// Elbow detection on the sorted relevance curve.
///
/// Confident result sets show a score cliff after the true matches;
/// everything below the elbow is tail noise. The trim keeps at least
/// `minimumKeep` results and stops at the first drop >= `dropThreshold`.
enum SearchElbowTrim {
    static let defaultDropThreshold = 0.25

    /// Returns the index after the largest score drop, or the full count
    /// when no qualifying drop exists.
    static func trimIndex(
        _ ranked: [SearchRankedResult], minimumKeep: Int = 3, dropThreshold: Double = defaultDropThreshold
    ) -> Int {
        guard ranked.count > minimumKeep else { return ranked.count }
        for index in minimumKeep..<ranked.count {
            if ranked[index - 1].relevance - ranked[index].relevance >= dropThreshold {
                return index
            }
        }
        return ranked.count
    }

    /// Trims a ranked list at its relevance elbow.
    static func trim(_ ranked: [SearchRankedResult], minimumKeep: Int = 3) -> [SearchRankedResult] {
        Array(ranked.prefix(trimIndex(ranked, minimumKeep: minimumKeep)))
    }
}
