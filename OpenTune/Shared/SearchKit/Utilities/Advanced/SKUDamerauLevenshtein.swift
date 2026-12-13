import Foundation

/// Optimal string alignment distance: insertions, deletions, substitutions and
/// transpositions each cost one. A swapped pair ("teh" vs "the") is one edit,
/// which matches how people mistype.
enum SKUDamerauLevenshtein {
    static func distance(_ lhs: [Character], _ rhs: [Character]) -> Int {
        let rows = lhs.count + 1
        let columns = rhs.count + 1
        if rows == 1 { return rhs.count }
        if columns == 1 { return lhs.count }

        var previousPrevious = [Int](repeating: 0, count: columns)
        var previous = Array(0..<columns)
        var current = [Int](repeating: 0, count: columns)

        for row in 1..<rows {
            current[0] = row
            for column in 1..<columns {
                let cost = lhs[row - 1] == rhs[column - 1] ? 0 : 1
                var value = min(
                    previous[column] + 1,
                    current[column - 1] + 1,
                    previous[column - 1] + cost
                )
                if row > 1, column > 1,
                   lhs[row - 1] == rhs[column - 2],
                   lhs[row - 2] == rhs[column - 1] {
                    value = min(value, previousPrevious[column - 2] + 1)
                }
                current[column] = value
            }
            previousPrevious = previous
            previous = current
            current = [Int](repeating: 0, count: columns)
        }
        return previous[columns - 1]
    }

    static func distance(_ lhs: String, _ rhs: String) -> Int {
        distance(Array(lhs.lowercased()), Array(rhs.lowercased()))
    }

    /// Similarity in 0...1 derived from the distance and the longer length.
    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(lhs.lowercased())
        let b = Array(rhs.lowercased())
        let longest = max(a.count, b.count)
        guard longest > 0 else { return 1 }
        return 1 - Double(distance(a, b)) / Double(longest)
    }
}
