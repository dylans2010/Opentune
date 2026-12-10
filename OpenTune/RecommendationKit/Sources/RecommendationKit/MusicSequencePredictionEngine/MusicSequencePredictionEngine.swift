import Foundation

public actor MusicSequencePredictionEngine {
    private struct Counter {
        var count: Int
        var lastAt: Date
    }

    private struct SessionEntry {
        var value: String
        var at: Date
    }

    private var trackTransitions: [String: [String: Counter]] = [:]
    private var artistTransitions: [String: [String: Counter]] = [:]
    private var lastTrackBySession: [UUID: SessionEntry] = [:]
    private var lastArtistBySession: [UUID: SessionEntry] = [:]
    private var processed: Set<UUID> = []
    private var processedOrder: [UUID] = []
    private let transitionHalfLife: TimeInterval

    private let maximumSessions = 128

    public init(transitionHalfLife: TimeInterval = 30 * 86_400) {
        self.transitionHalfLife = transitionHalfLife > 0 ? transitionHalfLife : 30 * 86_400
    }

    public func ingest(_ event: ListeningEvent) {
        guard processed.insert(event.id).inserted else { return }
        processedOrder.append(event.id)
        if processedOrder.count > 40_000 {
            let keep = Set(processedOrder.suffix(20_000))
            processed = keep
            processedOrder = Array(keep)
        }
        guard event.item.isTrack else { return }

        if let previous = lastTrackBySession[event.sessionID], previous.value != event.item.id {
            bump(&trackTransitions, from: previous.value, to: event.item.id, at: event.occurredAt)
        }
        lastTrackBySession[event.sessionID] = SessionEntry(value: event.item.id, at: event.occurredAt)
        evictSessions(&lastTrackBySession)

        let artist = event.item.artistKey
        if !artist.isEmpty {
            if let previous = lastArtistBySession[event.sessionID], previous.value != artist {
                bump(&artistTransitions, from: previous.value, to: artist, at: event.occurredAt)
            }
            lastArtistBySession[event.sessionID] = SessionEntry(value: artist, at: event.occurredAt)
            evictSessions(&lastArtistBySession)
        }
    }

    public func ingest(_ events: [ListeningEvent]) {
        for event in events { ingest(event) }
    }

    private func evictSessions(_ map: inout [UUID: SessionEntry]) {
        guard map.count > maximumSessions else { return }
        let excess = map.count - maximumSessions
        let oldest = map
            .sorted { $0.value.at < $1.value.at }
            .prefix(excess)
            .map { $0.key }
        for key in oldest { map.removeValue(forKey: key) }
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

    private func weight(_ counter: Counter, now: Date) -> Double {
        let elapsed = now.timeIntervalSince(counter.lastAt)
        guard elapsed > 0 else { return Double(counter.count) }
        return Double(counter.count) * pow(0.5, elapsed / transitionHalfLife)
    }

    public func likelihood(of candidate: MusicItem, after current: MusicItem?, now: Date = Date()) -> Double {
        guard let current else { return 0 }
        var score = 0.0
        if let targets = trackTransitions[current.id], let counter = targets[candidate.id] {
            let total = targets.values.reduce(0) { $0 + weight($1, now: now) }
            if total > 0 { score = weight(counter, now: now) / total }
        }
        if let targets = artistTransitions[current.artistKey], !current.artistKey.isEmpty {
            if let counter = targets[candidate.artistKey] {
                let total = targets.values.reduce(0) { $0 + weight($1, now: now) }
                if total > 0 { score = max(score, 0.6 * weight(counter, now: now) / total) }
            }
        }
        return AffinityMath.clamp(score, 0, 1)
    }

    public func hasTransitionEvidence(after current: MusicItem) -> Bool {
        if trackTransitions[current.id] != nil { return true }
        return !current.artistKey.isEmpty && artistTransitions[current.artistKey] != nil
    }

    public func successors(of current: MusicItem, limit: Int = 10, now: Date = Date()) -> [(trackID: String, probability: Double)] {
        guard let targets = trackTransitions[current.id] else { return [] }
        let total = targets.values.reduce(0) { $0 + weight($1, now: now) }
        guard total > 0 else { return [] }
        return targets
            .map { (trackID: $0.key, probability: weight($0.value, now: now) / total) }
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
