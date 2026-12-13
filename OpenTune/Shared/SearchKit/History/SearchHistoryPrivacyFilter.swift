import Foundation

/// Privacy filter for search history. Two kinds of exclusion:
///
/// - Marker queries: a query starting with `privateMarker` (default `!`) is
///   treated as an incognito search and never kept.
/// - Blocked keys: normalized texts the user explicitly marked private stay
///   out of history and out of suggestion replay until unblocked.
struct SearchHistoryPrivacyFilter: Codable, Sendable {
    static let privateMarker: Character = "!"

    private(set) var blockedKeys: Set<String>

    init(blockedKeys: Set<String> = []) {
        self.blockedKeys = blockedKeys
    }

    private enum CodingKeys: String, CodingKey {
        case blockedKeys
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        blockedKeys = try container.decodeIfPresent(Set<String>.self, forKey: .blockedKeys) ?? []
    }

    private static func key(for text: String) -> String {
        let normalized = SearchText.normalizedKey(text)
        return normalized.isEmpty ? SearchText.exactKey(text) : normalized
    }

    /// True when raw input carries the incognito marker. Returns the query
    /// text with the marker stripped so the caller can still run the search.
    static func strippedPrivateQuery(_ text: String) -> (query: String, isPrivate: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.first == privateMarker else { return (text, false) }
        let rest = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
        return (rest, true)
    }

    mutating func markPrivate(_ query: String) {
        let key = Self.key(for: query)
        if !key.isEmpty { blockedKeys.insert(key) }
    }

    mutating func unblock(_ query: String) {
        blockedKeys.remove(Self.key(for: query))
    }

    func isPrivate(_ query: String) -> Bool {
        let (stripped, marked) = Self.strippedPrivateQuery(query)
        return marked || blockedKeys.contains(Self.key(for: stripped))
    }

    /// Whether an entry may be recorded/displayed. Entity selections are
    /// allowed; query entries consult the blocklist.
    func allows(_ entry: SearchHistoryEntry) -> Bool {
        switch entry.content {
        case let .query(text):
            return !isPrivate(text)
        case .entity:
            return true
        }
    }

    func applied(to entries: [SearchHistoryEntry]) -> [SearchHistoryEntry] {
        entries.filter(allows)
    }
}
