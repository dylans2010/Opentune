import Foundation

/// A bounded summary of one listening session, derived from real events.
/// Session summaries are what "recurring listening behaviour" is learned
/// from; a single song never defines a routine.
public struct ListeningSessionSummary: Hashable, Sendable {
    public var sessionID: UUID
    public var startedAt: Date
    public var endedAt: Date
    public var trackCount: Int
    public var completedCount: Int
    public var skippedCount: Int
    public var distinctArtistCount: Int
    public var listenedSeconds: Double
    public var completionRate: Double
    public var artistKeys: [String]

    public init(
        sessionID: UUID,
        startedAt: Date,
        endedAt: Date,
        trackCount: Int,
        completedCount: Int,
        skippedCount: Int,
        distinctArtistCount: Int,
        listenedSeconds: Double,
        completionRate: Double,
        artistKeys: [String]
    ) {
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.trackCount = trackCount
        self.completedCount = completedCount
        self.skippedCount = skippedCount
        self.distinctArtistCount = distinctArtistCount
        self.listenedSeconds = listenedSeconds
        self.completionRate = completionRate
        self.artistKeys = artistKeys
    }
}

/// Groups events into listening sessions: a session ends on an explicit
/// `sessionEnded`, on a gap longer than `maximumGap`, or when the app
/// starts reporting a different session identifier. Nothing is invented:
/// a summary is only emitted for a session with real events.
public actor ListeningSessionTracker {
    public static let maximumGap: TimeInterval = 20 * 60

    private struct OpenSession {
        var events: [ListeningEvent] = []
    }

    private var open: [UUID: OpenSession] = [:]
    private var lastEventAt: Date?
    private var lastSessionID: UUID?
    private var completed: [ListeningSessionSummary] = []
    private let completedLimit: Int

    public init(completedLimit: Int = 200) {
        self.completedLimit = max(10, completedLimit)
    }

    /// Records the event and returns a summary when it closes a session
    /// (this event's own, or a previous session closed by a gap or by a
    /// session-identifier change).
    public func record(_ event: ListeningEvent) -> ListeningSessionSummary? {
        var closed: ListeningSessionSummary?
        if let lastEventAt, let lastSessionID,
           event.occurredAt.timeIntervalSince(lastEventAt) > Self.maximumGap {
            closed = close(lastSessionID)
        }
        if let lastSessionID, lastSessionID != event.sessionID {
            closed = close(lastSessionID) ?? closed
        }

        var session = open[event.sessionID] ?? OpenSession()
        session.events.append(event)
        open[event.sessionID] = session
        lastEventAt = event.occurredAt
        lastSessionID = event.sessionID

        if event.kind == .sessionEnded {
            return close(event.sessionID) ?? closed
        }
        return closed
    }

    /// Flushes every open session (used at app termination).
    public func flush(at date: Date = Date()) -> [ListeningSessionSummary] {
        var summaries: [ListeningSessionSummary] = []
        for id in open.keys {
            if let summary = close(id) { summaries.append(summary) }
        }
        lastEventAt = date
        lastSessionID = nil
        return summaries
    }

    public func recentSummaries(limit: Int = 20) -> [ListeningSessionSummary] {
        Array(completed.suffix(max(0, limit)))
    }

    public func clear() {
        open.removeAll()
        completed.removeAll()
        lastEventAt = nil
        lastSessionID = nil
    }

    private func close(_ id: UUID) -> ListeningSessionSummary? {
        guard let session = open.removeValue(forKey: id), !session.events.isEmpty else { return nil }
        let events = session.events
        let played = events.filter {
            $0.kind == .playbackCompleted || ($0.kind == .playbackAbandoned && $0.completionRatio >= 0.5)
        }
        let skips = events.filter { $0.kind == .skipped && $0.origin == .user }
        let startedAt = events.first?.occurredAt ?? Date()
        let endedAt = events.last?.occurredAt ?? startedAt
        let distinctArtists = Set(events.map(\.item.artistKey).filter { !$0.isEmpty })
        let listened = events.reduce(0.0) { $0 + $1.listenedSeconds }
        let summary = ListeningSessionSummary(
            sessionID: id,
            startedAt: startedAt,
            endedAt: endedAt,
            trackCount: events.count,
            completedCount: played.count,
            skippedCount: skips.count,
            distinctArtistCount: distinctArtists.count,
            listenedSeconds: listened,
            completionRate: played.count > 0
                ? Double(played.count) / Double(max(1, events.count))
                : 0,
            artistKeys: Array(distinctArtists.prefix(20))
        )
        completed.append(summary)
        if completed.count > completedLimit {
            completed.removeFirst(completed.count - completedLimit)
        }
        return summary
    }
}
