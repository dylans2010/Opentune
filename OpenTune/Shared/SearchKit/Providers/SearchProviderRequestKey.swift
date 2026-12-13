import Foundation

/// A canonical deduplication key for provider requests. Two requests equal
/// under this key may share one in-flight fetch or one cache slot.
struct SearchRequestDedupKey: Hashable, Sendable {
    var provider: SearchSourceID
    var text: String
    var category: SearchCategory
    var kind: String
    var limitBucket: Int
}

enum SearchRequestCanonicalizer {
    /// Requests within one bucket of each other reuse a fetch — a page for 20
    /// results satisfies a 24-result query as well as a fresh fetch would.
    static let limitBucketSize = 12

    /// Canonical request text: folded, punctuation-free, whitespace-collapsed.
    static func canonicalText(_ text: String) -> String {
        SearchText.normalizedKey(text)
    }

    /// Token-order-insensitive variant — two queries asking for the same
    /// words in a different order dedup to one fetch. Loose keys must only be
    /// used where result ordering does not matter.
    static func looseText(_ text: String) -> String {
        SearchText.tokens(ofNormalized: canonicalText(text)).sorted().joined(separator: " ")
    }

    static func limitBucket(_ limit: Int) -> Int {
        max(0, limit) / limitBucketSize
    }

    /// Kind discriminator covering every typed facet of a request.
    static func kind(_ request: SearchProviderRequest) -> String {
        var parts: [String] = []
        if let kind = request.category.entityKind { parts.append("c:" + kind.rawValue) }
        if let kind = request.intent.listKind { parts.append("l:" + kind.rawValue) }
        if let kind = request.intent.targetKind { parts.append("t:" + kind.rawValue) }
        if let kind = request.query.typeHint { parts.append("q:" + kind.rawValue) }
        return parts.sorted().joined(separator: "|")
    }

    /// Strict dedup key — same provider, text, category, kinds and limit
    /// bucket.
    static func dedupKey(for source: SearchSourceID, request: SearchProviderRequest) -> SearchRequestDedupKey {
        SearchRequestDedupKey(
            provider: source,
            text: canonicalText(request.trimmedRemoteText.isEmpty ? request.query.normalized : request.remoteText),
            category: request.category,
            kind: kind(request),
            limitBucket: limitBucket(request.limit)
        )
    }

    /// Loose dedup key — additionally insensitive to token order.
    static func looseDedupKey(for source: SearchSourceID, request: SearchProviderRequest) -> SearchRequestDedupKey {
        var key = dedupKey(for: source, request: request)
        key.text = SearchText.tokens(ofNormalized: key.text).sorted().joined(separator: " ")
        return key
    }

    /// True when two requests are interchangeable for caching purposes.
    static func isEquivalent(_ lhs: SearchProviderRequest, _ rhs: SearchProviderRequest, for source: SearchSourceID) -> Bool {
        dedupKey(for: source, request: lhs) == dedupKey(for: source, request: rhs)
    }
}
