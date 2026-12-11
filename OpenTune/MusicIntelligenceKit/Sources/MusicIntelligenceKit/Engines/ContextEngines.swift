import Foundation
import MusicIntelligenceCXX

/// Contextual affinity: output type × time bucket × genre. Sparse and decaying,
/// so a late-night headphone habit does not leak into a morning speaker session.
final class ContextIntelligenceEngine {
    private struct Cell { var value = 0.0; var updated = Date.distantPast }
    private var cells: [String: Cell] = [:]
    private let halfLife: TimeInterval = 30 * 86_400
    private let limit = 4_000

    private func key(_ context: MIContext, _ dimension: String) -> String {
        "\(context.output.rawValue)|\(context.timeBucket)|\(dimension)"
    }

    func observe(_ event: MIEvent, genre: String?, artist: String?) {
        let weight = event.reward ?? 0.5
        let dimensions = [genre.map { "g:\($0)" }, artist.map { "a:\($0)" }].compactMap { $0 }
        guard !dimensions.isEmpty else { return }
        for dimension in dimensions {
            let cellKey = key(event.context, dimension)
            var cell = cells[cellKey] ?? Cell()
            let factor = mi_kern_decay(event.at.timeIntervalSince(cell.updated), halfLife)
            cell.value = Double(mi_kern_ewma(Float(cell.value), Float(weight), 0.35, factor))
            cell.updated = event.at
            cells[cellKey] = cell
        }
        if cells.count > limit { evict() }
    }

    /// Multiplier in [0.85, 1.15] for a candidate in the current context.
    func multiplier(context: MIContext, genre: String?, artist: String?) -> Double {
        var raw = 0.0
        var weight = 0.0
        if let genre {
            if let cell = cells[key(context, "g:\(genre)")] {
                raw += (cell.value - 0.5) * 2 * 0.6
                weight += 0.6
            }
        }
        if let artist {
            if let cell = cells[key(context, "a:\(artist)")] {
                raw += (cell.value - 0.5) * 2 * 0.4
                weight += 0.4
            }
        }
        guard weight > 0 else { return 1 }
        let combined = raw / weight
        return 1 + max(-0.15, min(0.15, combined * 0.15))
    }

    func snapshot(limit: Int = 40) -> [String: Double] {
        cells.sorted { $0.value.value > $1.value.value }.prefix(limit)
            .reduce(into: [:]) { $0[$1.key] = $1.value.value }
    }

    private func evict() {
        let sorted = cells.sorted { $0.value.updated < $1.value.updated }
        for entry in sorted.prefix(max(0, cells.count - limit + 200)) {
            cells.removeValue(forKey: entry.key)
        }
    }
}

/// Time-of-week affinity learned from real plays.
final class TemporalIntelligenceEngine {
    private var slots: [Int: (value: Double, updated: Date)] = [:]
    private let halfLife: TimeInterval = 60 * 86_400

    func observe(_ event: MIEvent) {
        guard event.reward != nil else { return }
        let slot = event.context.timeBucket * 10 + event.context.weekday
        var entry = slots[slot] ?? (0.5, event.at)
        let factor = mi_kern_decay(event.at.timeIntervalSince(entry.updated), halfLife)
        entry.value = Double(mi_kern_ewma(Float(entry.value), Float(event.strength), 0.2, factor))
        entry.updated = event.at
        slots[slot] = entry
    }

    /// Small multiplier in [0.95, 1.05]; time of day is a nudge, not a verdict.
    func weight(for context: MIContext) -> Double {
        let slot = context.timeBucket * 10 + context.weekday
        guard let entry = slots[slot] else { return 1 }
        return 1 + max(-0.05, min(0.05, (entry.value - 0.5) * 0.2))
    }

    func busiest() -> (timeBucket: Int, weekday: Int, value: Double)? {
        guard let best = slots.max(by: { $0.value.value < $1.value.value }) else { return nil }
        return (best.key / 10, best.key % 10, best.value.value)
    }
}

/// Per-item facts derived only from real events.
final class MusicMemoryEngine {
    struct ItemMemory: Sendable {
        var plays = 0
        var completions = 0
        var earlySkips = 0
        var lateSkips = 0
        var replays = 0
        var listenedMs: Int64 = 0
        var firstPlayed: Date?
        var lastPlayed: Date?
        var lastSkipped: Date?
        var sessionCount = 0

        var skipRate: Double {
            let attempts = completions + earlySkips + lateSkips
            guard attempts > 0 else { return 0 }
            return Double(earlySkips + lateSkips) / Double(attempts)
        }

        var completionRate: Double {
            let attempts = completions + earlySkips + lateSkips
            guard attempts > 0 else { return 0 }
            return Double(completions) / Double(attempts)
        }
    }

    private var items: [String: ItemMemory] = [:]

    func apply(_ event: MIEvent) {
        guard let itemID = event.itemID else { return }
        // Only playback facts create memory. A like or a tap must not invent a
        // play count, or it would become a false session seed.
        switch event.kind {
        case .playbackStarted, .playbackCompleted, .playbackSkippedEarly,
             .playbackSkippedLate, .replayImmediate, .playbackPaused, .playbackResumed:
            break
        default:
            return
        }
        var memory = items[itemID] ?? ItemMemory()
        switch event.kind {
        case .playbackStarted:
            memory.plays += 1
            memory.firstPlayed = memory.firstPlayed ?? event.at
            memory.lastPlayed = event.at
            memory.sessionCount += 1
        case .playbackCompleted:
            memory.completions += 1
            memory.lastPlayed = event.at
        case .playbackSkippedEarly:
            memory.earlySkips += 1
            memory.lastSkipped = event.at
        case .playbackSkippedLate:
            memory.lateSkips += 1
            memory.lastSkipped = event.at
        case .replayImmediate:
            memory.replays += 1
        case .playbackPaused, .playbackResumed:
            memory.listenedMs += event.durationMs ?? 0
        default:
            break
        }
        items[itemID] = memory
    }

    func memory(for itemID: String) -> ItemMemory? { items[itemID] }

    var count: Int { items.count }

    func familiarity(_ itemID: String, now: Date = Date()) -> Double {
        guard let memory = items[itemID], memory.plays > 0 else { return 0 }
        let depth = min(1, log1p(Double(memory.plays)) / log1p(12))
        let quality = memory.completionRate
        let age = memory.lastPlayed.map { now.timeIntervalSince($0) } ?? .greatestFiniteMagnitude
        let recency = exp(-age / (45 * 86_400))
        return min(1, max(0, depth * (0.45 + 0.55 * quality) * (0.4 + 0.6 * recency)))
    }

    func forgotten(threshold: Double = 0.25, minimumPlays: Int = 2, now: Date = Date()) -> [String] {
        items.filter { _, memory in
            let listens = memory.plays + memory.completions
            guard listens >= minimumPlays, memory.skipRate < 0.45 else { return false }
            let age = memory.lastPlayed.map { now.timeIntervalSince($0) } ?? 0
            return age >= 60 * 86_400
        }
        .map(\.key)
    }

    func snapshot(limit: Int) -> [(id: String, memory: ItemMemory)] {
        items.sorted { $0.value.plays > $1.value.plays }.prefix(limit).map { ($0.key, $0.value) }
    }

    func wipe() {
        items.removeAll()
    }
}

/// Novelty/familiarity budget per request.
final class DiscoveryIntelligenceEngine {
    func novelty(item: MIMusicItem, memory: MusicMemoryEngine.ItemMemory?, globalGenreFrequency: Double, requestNovelty: Double) -> Double {
        let familiarity: Double
        if let memory, memory.plays > 0 {
            familiarity = min(1, log1p(Double(memory.plays)) / log1p(15)) * (0.5 + 0.5 * memory.completionRate)
        } else {
            familiarity = 0
        }
        let rarity = 1 - min(1, max(0, globalGenreFrequency))
        let target = min(1, max(0, requestNovelty))
        // Reward matching the requested novelty; penalise both extremes.
        let observed = 0.6 * (1 - familiarity) + 0.4 * rarity
        return 1 - min(1, abs(observed - target) * 1.6)
    }

    func explorationEligible(memory: MusicMemoryEngine.ItemMemory?, threshold: Int) -> Bool {
        guard let memory else { return true }
        return memory.plays < threshold
    }
}
