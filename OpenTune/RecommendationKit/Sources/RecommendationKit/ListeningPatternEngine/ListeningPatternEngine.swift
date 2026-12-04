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

    private var coOccurrences: [String: Counter] = [:]
    private var replays: [String: Counter] = [:]
    private var hourRoutines: [String: Counter] = [:]
    private var lastSessionArtist: [UUID: String] = [:]
    private var processed: Set<UUID> = []
    private var processedOrder: [UUID] = []
    private let minimumObservations: Int

    public init(minimumObservations: Int = 3) {
        self.minimumObservations = max(2, minimumObservations)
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

        if let previous = lastSessionArtist[event.sessionID], previous != artist {
            increment(&coOccurrences, key: "\(previous)|\(artist)", at: event.occurredAt)
            increment(&coOccurrences, key: "\(artist)|\(previous)", at: event.occurredAt)
        }
        lastSessionArtist[event.sessionID] = artist
        if lastSessionArtist.count > 128 {
            lastSessionArtist.removeAll(keepingCapacity: true)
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

    private func patterns(from map: [String: Counter], kind: ListeningPattern.Kind) -> [ListeningPattern] {
        map.compactMap { entry in
            guard entry.value.count >= minimumObservations else { return nil }
            let parts = entry.key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let confidence = AffinityMath.confidence(observations: Double(entry.value.count), mass: 4)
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

    /// Every pattern with enough observations, most confident first.
    public func patterns(limit: Int = 100) -> [ListeningPattern] {
        var all = patterns(from: coOccurrences, kind: .artistCoOccurrence)
        all += patterns(from: replays, kind: .trackReplay).map {
            ListeningPattern(
                kind: .trackReplay,
                key: $0.key,
                partner: "",
                observations: $0.observations,
                confidence: $0.confidence,
                lastObservedAt: $0.lastObservedAt
            )
        }
        all += patterns(from: hourRoutines, kind: .hourRoutine)
        return all
            .sorted {
                if $0.confidence != $1.confidence { return $0.confidence > $1.confidence }
                return $0.key < $1.key
            }
            .prefix(max(0, limit))
            .map { $0 }
    }

    /// Artists that this user tends to play right after `artist`.
    public func successors(of artist: String, limit: Int = 10) -> [ListeningPattern] {
        coOccurrences.compactMap { entry -> ListeningPattern? in
            let parts = entry.key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, String(parts[0]) == artist else { return nil }
            guard entry.value.count >= minimumObservations else { return nil }
            return ListeningPattern(
                kind: .artistCoOccurrence,
                key: artist,
                partner: String(parts[1]),
                observations: entry.value.count,
                confidence: AffinityMath.confidence(observations: Double(entry.value.count), mass: 4),
                lastObservedAt: entry.value.lastAt
            )
        }
        .sorted { $0.confidence > $1.confidence }
        .prefix(max(0, limit))
        .map { $0 }
    }

    /// How strongly this user replays the track (0...1).
    public func replayStrength(for trackID: String) -> Double {
        guard let counter = replays[trackID] else { return 0 }
        return AffinityMath.confidence(observations: Double(counter.count), mass: 3)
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
