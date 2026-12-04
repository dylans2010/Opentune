import Foundation

/// One recurring musical behaviour, learned from real observations with
/// an explicit observation count and confidence. Coincidences stay at
/// low confidence instead of being reported as established patterns.
public struct ListeningPattern: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case artistCoOccurrence
        case genreCoOccurrence
        case trackReplay
        case sessionSequence
        case hourRoutine
    }

    public var kind: Kind
    public var key: String
    public var partner: String
    public var observations: Int
    public var confidence: Double
    public var lastObservedAt: Date

    public init(
        kind: Kind,
        key: String,
        partner: String,
        observations: Int,
        confidence: Double,
        lastObservedAt: Date
    ) {
        self.kind = kind
        self.key = key
        self.partner = partner
        self.observations = max(0, observations)
        self.confidence = confidence.isFinite ? AffinityMath.clamp(confidence, 0, 1) : 0
        self.lastObservedAt = lastObservedAt
    }
}

/// Learns patterns that only exist when they repeat often enough. It
/// counts observations rather than storing a session log, so memory stays
/// bounded and every reported pattern carries its own evidence count.
public actor ListeningPatternEngine {
    private struct Counter {
        var count: Int
        var lastAt: Date
    }

    private struct SessionEntry {
        var artist: String
        var at: Date
    }

    private var coOccurrences: [String: Counter] = [:]
    private var replays: [String: Counter] = [:]
    private var hourRoutines: [String: Counter] = [:]
    private var lastSessionArtist: [UUID: SessionEntry] = [:]
    private var processed: Set<UUID> = []
    private var processedOrder: [UUID] = []
    private let minimumObservations: Int
    private let observationHalfLife: TimeInterval

    public init(minimumObservations: Int = 3, observationHalfLife: TimeInterval = 60 * 86_400) {
        self.minimumObservations = max(2, minimumObservations)
        self.observationHalfLife = observationHalfLife > 0 ? observationHalfLife : 60 * 86_400
    }

    /// Adds the event's evidence. Duplicate events are ignored.
    public func ingest(_ event: ListeningEvent) {
        guard processed.insert(event.id).inserted else { return }
        processedOrder.append(event.id)
        if processedOrder.count > 40_000 {
            let keep = Set(processedOrder.suffix(20_000))
            processedOrder = Array(keep)
            processed = keep
        }
        guard event.item.isTrack else { return }

        let artist = event.item.artistKey
        guard !artist.isEmpty else { return }

        if let previous = lastSessionArtist[event.sessionID], previous.artist != artist {
            increment(&coOccurrences, key: "\(previous.artist)|\(artist)", at: event.occurredAt)
            increment(&coOccurrences, key: "\(artist)|\(previous.artist)", at: event.occurredAt)
        }
        lastSessionArtist[event.sessionID] = SessionEntry(artist: artist, at: event.occurredAt)
        if lastSessionArtist.count > 128 {
            // Evict the oldest quarter instead of every session: a long
            // listen must not lose all of its session state.
            let excess = lastSessionArtist.count - 128
            for key in lastSessionArtist.sorted(by: { $0.value.at < $1.value.at }).prefix(excess).map({ $0.key }) {
                lastSessionArtist.removeValue(forKey: key)
            }
        }

        if event.completionRatio >= 0.9 || event.kind == .playbackCompleted {
            increment(&replays, key: event.item.id, at: event.occurredAt)
        }

        if event.kind == .playbackCompleted || event.kind == .recommendationAccepted {
            let hour = TemporalIntelligenceEngine.hourKey(for: event.occurredAt)
            increment(&hourRoutines, key: "\(hour)|\(artist)", at: event.occurredAt)
        }
    }

    public func ingest(_ events: [ListeningEvent]) {
        for event in events { ingest(event) }
    }

    private func increment(_ map: inout [String: Counter], key: String, at date: Date) {
        var counter = map[key] ?? Counter(count: 0, lastAt: date)
        counter.count += 1
        counter.lastAt = date
        map[key] = counter
        if map.count > 8_192 {
            let strongest = map.sorted { $0.value.count > $1.value.count }.prefix(4_096)
            map = Dictionary(uniqueKeysWithValues: strongest.map { ($0.key, $0.value) })
        }
    }

    /// A true half-life decay on the evidence: a pattern observed months
    /// ago is weaker than one observed yesterday, so a stale routine stops
    /// passing the observation floor on its own.
    private func decayed(_ counter: Counter, now: Date) -> Double {
        let elapsed = now.timeIntervalSince(counter.lastAt)
        guard elapsed > 0 else { return Double(counter.count) }
        return Double(counter.count) * pow(0.5, elapsed / observationHalfLife)
    }

    private func patterns(from map: [String: Counter], kind: ListeningPattern.Kind, now: Date) -> [ListeningPattern] {
        map.compactMap { entry in
            let decayedCount = decayed(entry.value, now: now)
            guard decayedCount >= Double(minimumObservations) else { return nil }
            let parts = entry.key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let confidence = AffinityMath.confidence(observations: decayedCount, mass: 4)
            return ListeningPattern(
                kind: kind,
                key: String(parts[0]),
                partner: String(parts[1]),
                observations: entry.value.count,
                confidence: confidence,
                lastObservedAt: entry.value.lastAt
            )
        }
    }

    /// Every pattern with enough (decayed) observations, most confident
    /// first.
    public func patterns(limit: Int = 100, now: Date = Date()) -> [ListeningPattern] {
        var all = patterns(from: coOccurrences, kind: .artistCoOccurrence, now: now)
        all += patterns(from: replays, kind: .trackReplay, now: now).map {
            ListeningPattern(
                kind: .trackReplay,
                key: $0.key,
                partner: "",
                observations: $0.observations,
                confidence: $0.confidence,
                lastObservedAt: $0.lastObservedAt
            )
        }
        all += patterns(from: hourRoutines, kind: .hourRoutine, now: now)
        return all
            .sorted {
                if $0.confidence != $1.confidence { return $0.confidence > $1.confidence }
                return $0.key < $1.key
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    /// Artists that this user tends to play right after `artist`.
    public func successors(of artist: String, limit: Int = 10, now: Date = Date()) -> [ListeningPattern] {
        coOccurrences.compactMap { entry -> ListeningPattern? in
            let parts = entry.key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, String(parts[0]) == artist else { return nil }
            let decayedCount = decayed(entry.value, now: now)
            guard decayedCount >= Double(minimumObservations) else { return nil }
            return ListeningPattern(
                kind: .artistCoOccurrence,
                key: artist,
                partner: String(parts[1]),
                observations: entry.value.count,
                confidence: AffinityMath.confidence(observations: decayedCount, mass: 4),
                lastObservedAt: entry.value.lastAt
            )
        }
        .sorted { $0.confidence > $1.confidence }
        .prefix(max(0, limit))
        .map { $0 }
    }

    /// How strongly this user replays the track (0...1), with the
    /// evidence decayed by its half-life.
    public func replayStrength(for trackID: String, now: Date = Date()) -> Double {
        guard let counter = replays[trackID] else { return 0 }
        return AffinityMath.confidence(observations: decayed(counter, now: now), mass: 3)
    }

    public func reset() {
        coOccurrences.removeAll()
        replays.removeAll()
        hourRoutines.removeAll()
        lastSessionArtist.removeAll()
        processed.removeAll()
        processedOrder.removeAll()
    }
}
