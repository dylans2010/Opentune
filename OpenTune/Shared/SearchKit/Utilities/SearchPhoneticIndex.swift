import Foundation

/// A two-level lookup index: exact normalized keys plus Soundex-style
/// phonetic buckets built on `SearchPhoneticEncoder`, so artist-name queries
/// recover from misspellings ("tayler swift" → "taylor swift").
struct SearchPhoneticIndex<Value: Hashable & Sendable>: Sendable {
    private struct Entry: Hashable, Sendable {
        var normalized: String
        var phoneticKey: String
        var tokenKeys: [String]
        var value: Value
    }

    private var entries: [Entry] = []
    private var byNormalized: [String: [Int]] = [:]
    private var byPhoneticKey: [String: [Int]] = [:]
    private var byTokenKey: [String: [Int]] = [:]

    init() {}

    var count: Int { entries.count }

    /// Adds a name → value mapping. The name's normalized key is the exact
    /// level; its phonetic key is the fallback level.
    mutating func insert(name: String, value: Value) {
        let normalized = SearchText.normalizedKey(name)
        guard !normalized.isEmpty else { return }
        let tokenKeys = SearchText.tokens(ofNormalized: normalized)
            .map { SearchPhoneticEncoder.tokenKey(for: $0) }
            .filter { !$0.isEmpty }
        let phoneticKey = tokenKeys.joined(separator: " ")
        let index = entries.count
        entries.append(Entry(normalized: normalized, phoneticKey: phoneticKey, tokenKeys: tokenKeys, value: value))
        byNormalized[normalized, default: []].append(index)
        if !phoneticKey.isEmpty { byPhoneticKey[phoneticKey, default: []].append(index) }
        for key in Set(tokenKeys) { byTokenKey[key, default: []].append(index) }
    }

    /// Values whose name exactly matches `name` after normalization.
    func exactMatches(for name: String) -> [Value] {
        let key = SearchText.normalizedKey(name)
        return (byNormalized[key] ?? []).map { entries[$0].value }
    }

    /// Values whose whole-name phonetic key equals the query's — the first
    /// line of defense against misspellings.
    func phoneticMatches(for name: String) -> [Value] {
        let key = phoneticKey(for: name)
        guard !key.isEmpty else { return [] }
        return (byPhoneticKey[key] ?? []).map { entries[$0].value }
    }

    /// Values that share at least one *rare* token phonetic key with the
    /// query — a looser fallback for partially-correct multi-word names.
    func tokenMatches(for name: String) -> [Value] {
        let keys = SearchText.tokens(ofNormalized: SearchText.normalizedKey(name))
            .map { SearchPhoneticEncoder.tokenKey(for: $0) }
            .filter { !$0.isEmpty }
        guard !keys.isEmpty else { return [] }
        var hits: [Int: Int] = [:]
        for key in keys {
            for index in byTokenKey[key] ?? [] { hits[index, default: 0] += 1 }
        }
        return hits
            .filter { $0.value == keys.count || $0.value >= 2 }
            .sorted { $0.value > $1.value }
            .map { entries[$0.key].value }
    }

    /// Exact matches first; otherwise phonetic, then per-token fallback.
    func lookup(_ name: String) -> [Value] {
        let exact = exactMatches(for: name)
        if !exact.isEmpty { return exact }
        let phonetic = phoneticMatches(for: name)
        if !phonetic.isEmpty { return phonetic }
        return tokenMatches(for: name)
    }

    private func phoneticKey(for name: String) -> String {
        SearchText.tokens(ofNormalized: SearchText.normalizedKey(name))
            .map { SearchPhoneticEncoder.tokenKey(for: $0) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
