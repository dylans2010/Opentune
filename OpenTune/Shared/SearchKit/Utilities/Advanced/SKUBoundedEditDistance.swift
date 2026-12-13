import Foundation

/// Levenshtein distance that gives up once the budget is exceeded. Cheaper
/// than the full matrix for typo detection, where only "close or not" matters.
enum SKUBoundedEditDistance {
    /// Returns the distance when it is at most `maximum`, otherwise nil.
    static func distance(_ lhs: String, _ rhs: String, maximum: Int) -> Int? {
        let a = Array(lhs.lowercased())
        let b = Array(rhs.lowercased())
        guard maximum >= 0 else { return nil }
        if abs(a.count - b.count) > maximum { return nil }

        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)

        for row in 1...max(1, a.count) {
            guard row <= a.count else { break }
            current[0] = row
            var rowMinimum = current[0]
            for column in 1...max(1, b.count) where column <= b.count {
                let cost = a[row - 1] == b[column - 1] ? 0 : 1
                current[column] = min(
                    previous[column] + 1,
                    current[column - 1] + 1,
                    previous[column - 1] + cost
                )
                rowMinimum = min(rowMinimum, current[column])
            }
            if rowMinimum > maximum { return nil }
            swap(&previous, &current)
            current = [Int](repeating: 0, count: b.count + 1)
        }
        let result = previous[b.count]
        return result <= maximum ? result : nil
    }

    static func isWithin(_ lhs: String, _ rhs: String, maximum: Int) -> Bool {
        distance(lhs, rhs, maximum: maximum) != nil
    }
}
