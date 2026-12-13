import Foundation

/// Jaro-Winkler similarity in 0...1 with the common-prefix bonus. Good for
/// names where the beginning carries the signal ("Beatles" / "Beatle").
enum SKUJaroWinkler {
    static func similarity(_ lhs: String, _ rhs: String, prefixScale: Double = 0.1) -> Double {
        let a = Array(lhs.lowercased())
        let b = Array(rhs.lowercased())
        guard !a.isEmpty, !b.isEmpty else { return a.isEmpty && b.isEmpty ? 1 : 0 }

        let window = max(0, max(a.count, b.count) / 2 - 1)
        var aMatched = [Bool](repeating: false, count: a.count)
        var bMatched = [Bool](repeating: false, count: b.count)
        var matches = 0

        for index in a.indices {
            let start = max(0, index - window)
            let end = min(b.count - 1, index + window)
            guard start <= end else { continue }
            for other in start...end where !bMatched[other] && a[index] == b[other] {
                aMatched[index] = true
                bMatched[other] = true
                matches += 1
                break
            }
        }
        guard matches > 0 else { return 0 }

        var transpositions = 0
        var otherIndex = 0
        for index in a.indices where aMatched[index] {
            while !bMatched[otherIndex] { otherIndex += 1 }
            if a[index] != b[otherIndex] { transpositions += 1 }
            otherIndex += 1
        }

        let matchCount = Double(matches)
        let jaro = (
            matchCount / Double(a.count)
                + matchCount / Double(b.count)
                + (matchCount - Double(transpositions) / 2) / matchCount
        ) / 3

        var prefix = 0
        for (left, right) in zip(a, b) where left == right {
            prefix += 1
            if prefix == 4 { break }
        }
        return min(1, jaro + Double(prefix) * prefixScale * (1 - jaro))
    }

    /// True when two names are close enough to be the same entity.
    static func isLikelySame(_ lhs: String, _ rhs: String, threshold: Double = 0.92) -> Bool {
        similarity(lhs, rhs) >= threshold
    }
}
