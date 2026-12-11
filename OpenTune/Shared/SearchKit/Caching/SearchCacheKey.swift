import CryptoKit
import Foundation

enum SearchCacheSchema {
    static let version = 3  // v3: SearchPersonalSignals gained externalAffinity
}

struct SearchCacheKey: Hashable, Sendable {
    private(set) var storageKey: String
    private(set) var queryLength: Int

    init(query: SearchAnalyzedQuery, category: SearchCategory, providerSignature: String, isOffline: Bool) {
        let text = query.normalized.isEmpty ? query.exactKey : query.normalized
        let parts = [
            "v\(SearchCacheSchema.version)",
            providerSignature.replacingOccurrences(of: "|", with: "/"),
            category.rawValue,
            isOffline ? "offline" : "online",
            "scope=\(query.scopeHint.rawValue)",
            "type=\(query.typeHint?.rawValue ?? "any")",
            query.wantsLyrics ? "lyrics" : "plain",
            text
        ]
        storageKey = parts.joined(separator: "|")
        queryLength = text.count
    }

    var fileName: String { SearchCacheHash.hex(storageKey) + ".json" }

    static func suggestionKey(for input: String) -> String? {
        let normalized = SearchText.normalizedKey(input)
        let text = normalized.isEmpty ? SearchText.exactKey(input) : normalized
        guard !text.isEmpty else { return nil }
        return "v\(SearchCacheSchema.version)|suggestions|\(text)"
    }
}

enum SearchCacheHash {
    static func hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    static func shard(for identifier: String, count: Int) -> Int {
        let first = SHA256.hash(data: Data(identifier.utf8)).first { _ in true } ?? 0
        return Int(first) % max(count, 1)
    }
}
