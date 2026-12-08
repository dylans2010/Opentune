import Foundation

enum SearchEditDistance {
    static func allowedEdits(forLength length: Int) -> Int {
        switch length {
        case ..<3: return 0
        case 3...5: return 1
        case 6...9: return 2
        default: return 3
        }
    }

    static func distance(_ lhs: String, _ rhs: String, limit: Int) -> Int? {
        distance(Array(lhs.unicodeScalars), Array(rhs.unicodeScalars), limit: limit)
    }

    static func distance(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar], limit: Int) -> Int? {
        if a == b { return 0 }
        let n = a.count
        let m = b.count
        guard abs(n - m) <= limit else { return nil }
        if n == 0 { return m <= limit ? m : nil }
        if m == 0 { return n <= limit ? n : nil }
        var previousPrevious = [Int](repeating: 0, count: m + 1)
        var previous = Array(0...m)
        var current = [Int](repeating: 0, count: m + 1)
        for i in 1...n {
            current[0] = i
            var rowMinimum = current[0]
            for j in 1...m {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var value = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    value = min(value, previousPrevious[j - 2] + 1)
                }
                current[j] = value
                if value < rowMinimum { rowMinimum = value }
            }
            if rowMinimum > limit { return nil }
            swap(&previousPrevious, &previous)
            swap(&previous, &current)
        }
        let result = previous[m]
        return result <= limit ? result : nil
    }

    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(lhs.unicodeScalars)
        let b = Array(rhs.unicodeScalars)
        let longest = max(a.count, b.count)
        guard longest > 0 else { return 1 }
        guard let edits = distance(a, b, limit: longest) else { return 0 }
        return 1 - Double(edits) / Double(longest)
    }

    static func fuzzyTokenMatch(_ queryToken: String, _ candidateToken: String) -> Int? {
        let limit = allowedEdits(forLength: queryToken.unicodeScalars.count)
        guard limit > 0 else { return queryToken == candidateToken ? 0 : nil }
        return distance(queryToken, candidateToken, limit: limit)
    }

    static func trigrams(_ text: String) -> [String] {
        let scalars = Array(("  " + text + " ").unicodeScalars)
        guard scalars.count >= 3 else { return [] }
        var result: [String] = []
        result.reserveCapacity(scalars.count - 2)
        for index in 0...(scalars.count - 3) {
            var gram = String.UnicodeScalarView()
            gram.append(contentsOf: scalars[index..<(index + 3)])
            result.append(String(gram))
        }
        return result
    }
}
