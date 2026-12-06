import Foundation

/// Lexicographic fractional indexing helper for conflict-free collaborative playlist and queue ordering.
/// Keys sort cleanly in standard ASCII / UTF-8 / Firestore lexicographical order.
public enum FractionalOrderIndex {
    // Base-62 digits sorted strictly in ascending ASCII order: 0-9 < A-Z < a-z.
    private static let digits: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    private static let digitIndex: [Character: Int] = {
        var map: [Character: Int] = [:]
        map.reserveCapacity(digits.count)
        for (i, ch) in digits.enumerated() {
            map[ch] = i
        }
        return map
    }()

    private static let base = digits.count // 62
    private static let zeroDigit: Character = "0"
    private static let midDigit: Character = "V" // index 31

    /// Returns an initial key suitable for the first item in an empty list.
    public static func initialKey() -> String {
        String(midDigit)
    }

    /// Generates a key strictly ordered between `before` and `after` in lexicographic order.
    /// - Parameters:
    ///   - before: Optional lower bound key (nil means insert at the beginning).
    ///   - after: Optional upper bound key (nil means append at the end).
    /// - Returns: A new order key satisfying `before < key < after`.
    public static func between(_ before: String?, _ after: String?) throws -> String {
        if let before, let after {
            guard before < after else {
                throw SocialError.conflict("Cannot generate order key: lower bound '\(before)' is not less than upper bound '\(after)'.")
            }
        }
        if let before {
            try validateKey(before)
        }
        if let after {
            try validateKey(after)
        }

        let lower = before ?? ""
        let upper = after ?? ""
        return try midpoint(lower: lower, upper: upper)
    }

    /// Generates `count` evenly spaced keys strictly between `before` and `after`.
    public static func generateKeys(count: Int, between before: String?, and after: String?) throws -> [String] {
        guard count > 0 else { return [] }
        if count == 1 {
            return [try between(before, after)]
        }

        var result: [String] = []
        result.reserveCapacity(count)

        func fill(low: String?, high: String?, remaining: Int) throws {
            guard remaining > 0 else { return }
            let mid = try between(low, high)
            let leftCount = (remaining - 1) / 2
            let rightCount = remaining - 1 - leftCount
            try fill(low: low, high: mid, remaining: leftCount)
            result.append(mid)
            try fill(low: mid, high: high, remaining: rightCount)
        }

        try fill(low: before, high: after, remaining: count)
        return result
    }

    /// Compares two fractional order keys in canonical ASCII order.
    public static func isOrderedBefore(_ lhs: String, _ rhs: String) -> Bool {
        lhs < rhs
    }

    // MARK: - Internal Math

    private static func validateKey(_ key: String) throws {
        guard !key.isEmpty else {
            throw SocialError.invalidPayload("Order key cannot be empty.")
        }
        for ch in key {
            guard digitIndex[ch] != nil else {
                throw SocialError.invalidPayload("Order key contains invalid character '\(ch)'.")
            }
        }
    }

    private static func midpoint(lower: String, upper: String) throws -> String {
        let lowerChars = Array(lower)
        let upperChars = Array(upper)
        var prefix: [Character] = []

        var i = 0
        while true {
            let lowVal = i < lowerChars.count ? (digitIndex[lowerChars[i]] ?? 0) : 0
            let highVal = i < upperChars.count ? (digitIndex[upperChars[i]] ?? base) : base

            if lowVal == highVal {
                prefix.append(digits[lowVal])
                i += 1
                continue
            }

            if highVal - lowVal > 1 {
                let midVal = (lowVal + highVal) / 2
                prefix.append(digits[midVal])
                return String(prefix)
            }

            // Adjacent digits (highVal == lowVal + 1): keep lowVal and continue subdividing
            // against an unbounded upper tail (base) since any suffix on lowVal is < highVal.
            prefix.append(digits[lowVal])
            i += 1
            while true {
                let nextLow = i < lowerChars.count ? (digitIndex[lowerChars[i]] ?? 0) : 0
                if nextLow < base - 1 {
                    let midVal = (nextLow + base) / 2
                    prefix.append(digits[midVal])
                    return String(prefix)
                }
                prefix.append(digits[base - 1])
                i += 1
            }
        }
    }
}
