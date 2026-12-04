import Foundation

/// Learns which tracks and artists follow which inside real listening
/// sessions, with observation counts, and predicts the next candidate's
/// likelihood. Nothing here is a neural sequence model unless one is
/// actually trained; this is a count-based first-order transition model.
public actor MusicSequencePredictionEngine {
    private struct Counter {
        var count: Int
        var lastAt: Date
    }

    private var trackTransitions: [String: [String: Counter]] = [:]
    private var artistTransitions: [String: [String: Counter]] = [:]
    private var lastTrackBySession: [UUID: String] = [:]
    private var lastArtistBySession: [UUID: String] = [:]
    private var processed: Set<UUID> = []
    private var processedOrder: [UUID] = []

    public init() {}

    public func ingest(_ event: ListeningEvent) {
        guard processed.insert(event.id).inserted else { return }
        processedOrder.append(event.id)
        if processedOrder.count > 40_000 {
            let keep = Set(processedOrder.suffix(20_000))
            processed = keep
            processedOrder = Array(keep)
        }
        guard event.item.isTrack else { return }

        if let previous = lastTrackBySession[event.sessionID], previous != event.item.id {
            bump(&trackTransitions, from: previous, to: event.item.id, at: event.occurredAt)
        }
        lastTrackBySession[event.sessionID] = event.item.id

        let artist = event.item.artistKey
        if !artist.isEmpty {
            if let previous = lastArtistBySession[event.sessionID], previous != artist {
                bump(&artistTransitions, from: previous, to: artist, at: event.occurredAt)
            }
            lastArtistBySession[event.sessionID] = artist
        }
        if lastTrackBySession.count > 128 { lastTrackBySession.removeAll(keepingCapacity: true) }
        if lastArtistBySession.count > 128 { lastArtistBySession.removeAll(keepingCapacity: true) }
    }

    public func ingest(_ events: [ListeningEvent]) {
        for event in events { ingest(event) }
    }

    private func bump(_ map: inout [String: [String: Counter]], from source: String, to target: String, at date: Date) {
        var targets = map[source] ?? [:]
        var counter = targets[target] ?? Counter(count: 0, lastAt: date)
        counter.count += 1
        counter.lastAt = date
        targets[target] = counter
        if targets.count > 64 {
            targets = Dictionary(
                uniqueKeysWithValues: targets.sorted { $0.value.count > $1.value.count }.prefix(32).map { ($0.key, $0.value) }
            )
        }
        map[source] = targets
        if map.count > 8_192 {
            map = Dictionary(
                uniqueKeysWithValues: map.sorted { $0.value.count > $1.value.count }.prefix(4_096).map { ($0.key, $0.value) }
            )
        }
    }

    /// How likely `candidate` is to follow `current` (0...1), from track
    /// transitions with artist transitions as a weaker fallback.
    public func likelihood(of candidate: MusicItem, after current: MusicItem?) -> Double {
        guard let current else { return 0 }
        var score = 0.0
        if let targets = trackTransitions[current.id], let counter = targets[candidate.id] {
            let total = targets.values.reduce(0) { $0 + $1.count }
            if total > 0 { score = Double(counter.count) / Double(total) }
        }
        if let targets = artistTransitions[current.artistKey], !current.artistKey.isEmpty {
            if let counter = targets[candidate.artistKey] {
                let total = targets.values.reduce(0) { $0 + $1.count }
                if total > 0 { score = max(score, 0.6 * Double(counter.count) / Double(total)) }
            }
        }
        return AffinityMath.clamp(score, 0, 1)
    }

    /// The most likely successors of `current`, with their probabilities.
    public func successors(of current: MusicItem, limit: Int = 10) -> [(trackID: String, probability: Double)] {
        guard let targets = trackTransitions[current.id] else { return [] }
        let total = targets.values.reduce(0) { $0 + $1.count }
        guard total > 0 else { return [] }
        return targets
            .map { (trackID: $0.key, probability: Double($0.value.count) / Double(total)) }
            .sorted {
                if $0.probability != $1.probability { return $0.probability > $1.probability }
                return $0.trackID < $1.trackID
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    public func reset() {
        trackTransitions.removeAll()
        artistTransitions.removeAll()
        lastTrackBySession.removeAll()
        lastArtistBySession.removeAll()
        processed.removeAll()
        processedOrder.removeAll()
    }
}
