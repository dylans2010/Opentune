import Foundation
import os

enum SearchEventCategory: String, Codable, Hashable, Sendable, CaseIterable {
    case query
    case suggestion
    case provider
    case cache
    case index
    case autocomplete
    case workload
    case error
}

/// One structured event. `fields` is stored already redacted — keys ending in
/// `.private` never reach the ring buffer with their value in the clear.
struct SearchEvent: Hashable, Sendable {
    var timestamp: Date
    var category: SearchEventCategory
    var name: String
    var fields: [String: String]
}

/// Bounded, chronologically ordered structured event log for search diagnostics.
/// Field keys ending in `.private` are replaced by a stable FNV-1a hash (the key
/// gains a `.hash` suffix) so identical query text can still be correlated in a
/// dump without ever storing the text itself.
final class SearchEventLog: Sendable {
    private struct State {
        var ring: [SearchEvent?]
        var writeIndex = 0
        var count = 0
        var recorded = 0
    }

    let capacity: Int
    private let state: OSAllocatedUnfairLock<State>

    init(capacity: Int = 512) {
        let resolved = max(capacity, 16)
        self.capacity = resolved
        state = OSAllocatedUnfairLock(initialState: State(ring: [SearchEvent?](repeating: nil, count: resolved)))
    }

    /// Events currently retained in the ring.
    var count: Int { state.withLock { $0.count } }

    /// Total events ever recorded, including overwritten ones.
    var recordedTotal: Int { state.withLock { $0.recorded } }

    func record(_ category: SearchEventCategory, _ name: String, fields: [String: String] = [:]) {
        record(SearchEvent(timestamp: Date(), category: category, name: name, fields: Self.redacted(fields)))
    }

    func record(_ event: SearchEvent) {
        state.withLock { state in
            state.ring[state.writeIndex] = event
            state.writeIndex = (state.writeIndex + 1) % state.ring.count
            state.count = min(state.count + 1, state.ring.count)
            state.recorded += 1
        }
    }

    /// Retained events in chronological order, optionally filtered by category.
    func events(category: SearchEventCategory? = nil, limit: Int = .max) -> [SearchEvent] {
        let ordered = snapshot()
        let filtered = category.map { kind in ordered.filter { $0.category == kind } } ?? ordered
        return Array(filtered.suffix(max(limit, 0)))
    }

    /// Everything currently retained, oldest first.
    func snapshot() -> [SearchEvent] {
        state.withLock { state in
            guard state.count > 0 else { return [] }
            var result: [SearchEvent] = []
            result.reserveCapacity(state.count)
            for offset in 0..<state.count {
                let index = (state.writeIndex - state.count + offset + state.ring.count) % state.ring.count
                if let event = state.ring[index] { result.append(event) }
            }
            return result
        }
    }

    func clear() {
        state.withLock { $0 = State(ring: [SearchEvent?](repeating: nil, count: $0.ring.count)) }
    }

    /// Replace every `*.private` value with a stable hash under a `.hash` key.
    static func redacted(_ fields: [String: String]) -> [String: String] {
        var result = [String: String](minimumCapacity: fields.count)
        for (key, value) in fields {
            if key.hasSuffix(".private") {
                result[String(key.dropLast(".private".count)) + ".hash"] = fnv1a(value)
            } else {
                result[key] = value
            }
        }
        return result
    }

    private static func fnv1a(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
