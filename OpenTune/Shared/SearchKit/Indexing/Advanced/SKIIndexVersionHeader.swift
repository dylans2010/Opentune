import Foundation

/// Version header stored next to the index. A schema bump makes the index
/// rebuildable rather than silently misread by an older build.
struct SKIIndexVersionHeader: Sendable, Equatable {
    static let current = SKIIndexVersionHeader(schema: 3, tokenizer: 2, ranking: 4)

    var schema: Int
    var tokenizer: Int
    var ranking: Int

    /// True when a stored header can be read by this build. A newer stored
    /// schema is not readable; an older one is upgraded by a rebuild.
    func isReadable(by other: SKIIndexVersionHeader) -> Bool {
        schema <= other.schema && tokenizer <= other.tokenizer
    }

    /// True when the ranking revision changed but the stored rows are still
    /// usable — only cached ranked output has to be dropped.
    func requiresRankingInvalidation(comparedTo other: SKIIndexVersionHeader) -> Bool {
        ranking != other.ranking && isReadable(by: other)
    }

    var storageKey: String { "\(schema).\(tokenizer).\(ranking)" }

    static func parse(_ raw: String?) -> SKIIndexVersionHeader? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return SKIIndexVersionHeader(schema: parts[0], tokenizer: parts[1], ranking: parts[2])
    }
}
