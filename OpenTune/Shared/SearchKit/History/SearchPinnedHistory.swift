import Foundation

/// Pinned history entries: items the user keeps at the top of Recent
/// regardless of age or pruning. The pin list is a small additive-decoding
/// model so it can live beside the history file.
struct SearchPinnedHistory: Codable, Sendable {
    static let defaultMaximumPins = 20

    private(set) var pins: [String: Date] // history entry id -> pinned at
    var maximumPins: Int

    init(maximumPins: Int = SearchPinnedHistory.defaultMaximumPins, pins: [String: Date] = [:]) {
        self.maximumPins = max(maximumPins, 1)
        self.pins = pins
    }

    private enum CodingKeys: String, CodingKey {
        case pins
        case maximumPins
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maximumPins: try container.decodeIfPresent(Int.self, forKey: .maximumPins) ?? Self.defaultMaximumPins,
            pins: try container.decodeIfPresent([String: Date].self, forKey: .pins) ?? [:]
        )
    }

    var isFull: Bool { pins.count >= maximumPins }

    func isPinned(_ entryID: String) -> Bool {
        pins[entryID] != nil
    }

    /// Pins an entry; returns false when the pin list is already full.
    @discardableResult
    mutating func pin(_ entryID: String, at now: Date = Date()) -> Bool {
        guard !entryID.isEmpty, pins[entryID] == nil else { return pins[entryID] != nil }
        guard !isFull else { return false }
        pins[entryID] = now
        return true
    }

    @discardableResult
    mutating func unpin(_ entryID: String) -> Bool {
        pins.removeValue(forKey: entryID) != nil
    }

    /// Drops pins for ids no longer present in the entry list.
    mutating func reconcile(keeping entryIDs: Set<String>) {
        pins = pins.filter { entryIDs.contains($0.key) }
    }

    /// Splits entries into pinned (most recently pinned first) and the rest,
    /// preserving each list's incoming order.
    func partition(_ entries: [SearchHistoryEntry]) -> (pinned: [SearchHistoryEntry], unpinned: [SearchHistoryEntry]) {
        var pinned: [SearchHistoryEntry] = []
        var unpinned: [SearchHistoryEntry] = []
        pinned.reserveCapacity(min(pins.count, entries.count))
        for entry in entries {
            if pins[entry.id] != nil { pinned.append(entry) } else { unpinned.append(entry) }
        }
        pinned.sort { (pins[$0.id] ?? .distantPast) > (pins[$1.id] ?? .distantPast) }
        return (pinned, unpinned)
    }

    /// Pinned entries first (by pin recency), then everything else untouched.
    func orderedForDisplay(_ entries: [SearchHistoryEntry]) -> [SearchHistoryEntry] {
        let (pinned, unpinned) = partition(entries)
        return pinned + unpinned
    }
}
