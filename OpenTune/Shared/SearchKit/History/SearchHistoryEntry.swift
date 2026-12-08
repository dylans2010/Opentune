import Foundation
import OpenTuneCore

struct SearchHistoryEntry: Codable, Hashable, Identifiable, Sendable {
    enum Content: Codable, Hashable, Sendable {
        case query(String)
        case entity(SearchEntity)
    }

    var id: String
    var content: Content
    var date: Date
    var selectionCount: Int

    init(id: String, content: Content, date: Date, selectionCount: Int = 1) {
        self.id = id
        self.content = content
        self.date = date
        self.selectionCount = max(selectionCount, 1)
    }

    init?(query text: String, date: Date = Date()) {
        guard let sanitized = Self.sanitizedQuery(text) else { return nil }
        let key = SearchText.normalizedKey(sanitized)
        self.init(
            id: "query:" + (key.isEmpty ? SearchText.exactKey(sanitized) : key),
            content: .query(sanitized),
            date: date
        )
    }

    init(entity: SearchEntity, date: Date = Date()) {
        self.init(id: entity.id, content: .entity(entity), date: date)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case content
        case date
        case selectionCount
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        content = try container.decode(Content.self, forKey: .content)
        date = try container.decode(Date.self, forKey: .date)
        selectionCount = max(try container.decodeIfPresent(Int.self, forKey: .selectionCount) ?? 1, 1)
    }

    static let maximumQueryLength = 120
    static let minimumQueryLength = 2

    static func sanitizedQuery(_ text: String) -> String? {
        let collapsed = SearchText.collapseWhitespace(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard collapsed.count >= minimumQueryLength else { return nil }
        return String(collapsed.prefix(maximumQueryLength))
    }

    var title: String {
        switch content {
        case let .query(text): return text
        case let .entity(entity): return entity.title
        }
    }

    var entity: SearchEntity? {
        if case let .entity(entity) = content { return entity }
        return nil
    }

    var isQuery: Bool {
        if case .query = content { return true }
        return false
    }

    var suggestion: SearchSuggestion {
        SearchSuggestion(text: title, origin: .history, entity: entity)
    }
}
