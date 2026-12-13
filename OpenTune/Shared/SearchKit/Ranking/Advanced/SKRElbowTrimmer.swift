import Foundation

/// Cuts a ranked list where the score curve flattens.
///
/// A result list often has a few strong hits and a long tail of weak matches.
/// Showing the tail hurts precision, so the trimmer finds the largest drop
/// between consecutive scores and cuts after it, subject to a minimum and
/// maximum length.
enum SKRElbowTrimmer {
    struct Cut: Equatable, Sendable {
        var length: Int
        var dropIndex: Int?
        var drop: Double
    }

    static func trim(_ scores: [Double], minimum: Int = 1, maximum: Int = Int.max) -> Cut {
        guard !scores.isEmpty else { return Cut(length: 0, dropIndex: nil, drop: 0) }
        var bestDrop = 0.0
        var bestIndex: Int?
        for index in 1..<scores.count {
            let drop = scores[index - 1] - scores[index]
            if drop > bestDrop {
                bestDrop = drop
                bestIndex = index
            }
        }
        var length = bestIndex ?? scores.count
        length = min(max(length, minimum), min(maximum, scores.count))
        return Cut(length: max(0, length), dropIndex: bestIndex, drop: bestDrop)
    }

    /// Trims only when the drop is larger than `threshold`; otherwise keeps
    /// everything up to `maximum`. A flat list returns `maximum`.
    static func trim(_ scores: [Double], minimum: Int, maximum: Int, threshold: Double) -> Cut {
        let base = trim(scores, minimum: minimum, maximum: maximum)
        guard base.drop >= threshold else {
            return Cut(length: min(maximum, scores.count), dropIndex: base.dropIndex, drop: base.drop)
        }
        return base
    }
}
