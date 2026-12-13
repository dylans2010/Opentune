import Foundation

/// Aggregate record of one search session. The decoder is strictly additive —
/// every field is `decodeIfPresent` with a default — so a summary persisted by
/// an older version always loads and new fields can be appended freely.
struct SearchSessionSummary: Codable, Hashable, Sendable {
    var schemaVersion: Int
    var sessionID: String
    var startedAt: Date?
    var endedAt: Date?
    var keystrokes: Int
    var submittedQueries: Int
    var suggestionImpressions: Int
    var suggestionSelections: Int
    var resultSelections: Int
    var zeroResultQueries: Int
    var totalLatencyMilliseconds: Double
    var latencySamples: Int
    var categoryUsage: [String: Int]
    var lastQuery: String?

    init(sessionID: String = UUID().uuidString, startedAt: Date? = nil) {
        self.schemaVersion = 1
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.endedAt = nil
        self.keystrokes = 0
        self.submittedQueries = 0
        self.suggestionImpressions = 0
        self.suggestionSelections = 0
        self.resultSelections = 0
        self.zeroResultQueries = 0
        self.totalLatencyMilliseconds = 0
        self.latencySamples = 0
        self.categoryUsage = [:]
        self.lastQuery = nil
    }

    var averageLatencyMilliseconds: Double? {
        latencySamples > 0 ? totalLatencyMilliseconds / Double(latencySamples) : nil
    }

    /// Result selections per submitted query.
    var selectionRate: Double? {
        submittedQueries > 0 ? Double(resultSelections) / Double(submittedQueries) : nil
    }

    var durationSeconds: TimeInterval? {
        guard let startedAt, let endedAt else { return nil }
        return endedAt.timeIntervalSince(startedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case sessionID
        case startedAt
        case endedAt
        case keystrokes
        case submittedQueries
        case suggestionImpressions
        case suggestionSelections
        case resultSelections
        case zeroResultQueries
        case totalLatencyMilliseconds
        case latencySamples
        case categoryUsage
        case lastQuery
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        sessionID = try container.decodeIfPresent(String.self, forKey: .sessionID) ?? ""
        startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt)
        endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        keystrokes = try container.decodeIfPresent(Int.self, forKey: .keystrokes) ?? 0
        submittedQueries = try container.decodeIfPresent(Int.self, forKey: .submittedQueries) ?? 0
        suggestionImpressions = try container.decodeIfPresent(Int.self, forKey: .suggestionImpressions) ?? 0
        suggestionSelections = try container.decodeIfPresent(Int.self, forKey: .suggestionSelections) ?? 0
        resultSelections = try container.decodeIfPresent(Int.self, forKey: .resultSelections) ?? 0
        zeroResultQueries = try container.decodeIfPresent(Int.self, forKey: .zeroResultQueries) ?? 0
        totalLatencyMilliseconds = try container.decodeIfPresent(Double.self, forKey: .totalLatencyMilliseconds) ?? 0
        latencySamples = try container.decodeIfPresent(Int.self, forKey: .latencySamples) ?? 0
        categoryUsage = try container.decodeIfPresent([String: Int].self, forKey: .categoryUsage) ?? [:]
        lastQuery = try container.decodeIfPresent(String.self, forKey: .lastQuery)
    }
}
