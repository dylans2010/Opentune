import Foundation

/// Builds stable cache keys for query strings: folded, whitespace-collapsed,
/// with `key:value` field terms sorted so orderings of the same filters share
/// a cache entry. A version tag invalidates keys when semantics change.
enum SearchCanonicalQueryKey {
    /// Bump whenever canonicalization rules change to bust stale caches.
    static let version = 1

    /// Canonical key for `raw`: normalized free text first, then the sorted
    /// `k:v` operator terms, so `a:1 b:2` and `b:2 a:1` share a key.
    static func canonical(_ raw: String, salt: String = "") -> String {
        var freeTokens: [String] = []
        var operators: [String] = []
        for piece in raw.split(separator: " ") {
            let pieceString = String(piece)
            if let colon = pieceString.firstIndex(of: ":"), colon != pieceString.startIndex {
                let key = SearchText.normalizedKey(String(pieceString[..<colon]))
                let value = SearchText.normalizedKey(String(pieceString[pieceString.index(after: colon)...]))
                operators.append(key + "=" + value)
            } else {
                freeTokens.append(contentsOf: SearchText.tokens(pieceString))
            }
        }
        let free = SearchText.collapseWhitespace(deduped(freeTokens).joined(separator: " "))
        let ops = operators.sorted().joined(separator: " ")
        var key = "v\(version)|" + free
        if !ops.isEmpty { key += "|" + ops }
        if !salt.isEmpty { key += "|" + salt }
        return key
    }

    /// Locale-salted canonical key — keeps different locales from sharing a
    /// cached interpretation.
    static func key(for raw: String, localeSalt: String) -> String {
        canonical(raw, salt: localeSalt)
    }

    /// Removes consecutive duplicate tokens ("the the beatles" → "the beatles").
    private static func deduped(_ tokens: [String]) -> [String] {
        var result: [String] = []
        for token in tokens where result.last != token {
            result.append(token)
        }
        return result
    }
}
