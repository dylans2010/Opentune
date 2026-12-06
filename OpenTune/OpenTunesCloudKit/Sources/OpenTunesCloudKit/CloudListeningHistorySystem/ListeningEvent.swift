import Foundation

/// A durable, account-level listening event.
///
/// Every event carries a stable, device-generated identifier; ingestion is
/// idempotent and order-independent, so duplicated or reordered uploads can
/// never inflate recommendation weights or statistics.
public struct ListeningEvent: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case songStarted
        case songCompleted
        case songSkipped
        case songReplayed
        case songFavorited
        case songDisliked
        case artistFollowed
        case recommendationAccepted
        case recommendationRejected
        case playlistPlayed
        case djFeedback
        case listeningSessionCompleted
    }

    public var id: String
    public var kind: Kind
    public var songID: String?
    public var artistID: String?
    public var albumID: String?
    public var playlistID: String?
    public var positionSeconds: Double?
    public var durationSeconds: Double?
    public var occurredAt: Date
    public var deviceID: DeviceID
    public var sessionID: SessionID?
    public var source: String?

    public init(
        id: String = CloudUUID.string(),
        kind: Kind,
        songID: String? = nil,
        artistID: String? = nil,
        albumID: String? = nil,
        playlistID: String? = nil,
        positionSeconds: Double? = nil,
        durationSeconds: Double? = nil,
        occurredAt: Date = Date(),
        deviceID: DeviceID,
        sessionID: SessionID? = nil,
        source: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.songID = songID
        self.artistID = artistID
        self.albumID = albumID
        self.playlistID = playlistID
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.occurredAt = occurredAt
        self.deviceID = deviceID
        self.sessionID = sessionID
        self.source = source
    }

    /// Whether the play reached the completion threshold (a skip is anything
    /// shorter, tracked separately).
    public var isCompletion: Bool {
        kind == .songCompleted
    }
}

/// Pure, order-independent aggregates derived from a set of events.
public struct ListeningAggregates: Codable, Sendable, Equatable {
    public var playCounts: [String: Int]
    public var completionCounts: [String: Int]
    public var skipCounts: [String: Int]
    public var replayCounts: [String: Int]
    public var favoriteCounts: [String: Int]
    public var artistPlayCounts: [String: Int]
    public var totalListeningSeconds: Double
    public var playsByHour: [Int: Int]
    public var playsByWeekday: [Int: Int]
    public var firstEventAt: Date?
    public var lastEventAt: Date?

    public init(
        playCounts: [String: Int] = [:],
        completionCounts: [String: Int] = [:],
        skipCounts: [String: Int] = [:],
        replayCounts: [String: Int] = [:],
        favoriteCounts: [String: Int] = [:],
        artistPlayCounts: [String: Int] = [:],
        totalListeningSeconds: Double = 0,
        playsByHour: [Int: Int] = [:],
        playsByWeekday: [Int: Int] = [:],
        firstEventAt: Date? = nil,
        lastEventAt: Date? = nil
    ) {
        self.playCounts = playCounts
        self.completionCounts = completionCounts
        self.skipCounts = skipCounts
        self.replayCounts = replayCounts
        self.favoriteCounts = favoriteCounts
        self.artistPlayCounts = artistPlayCounts
        self.totalListeningSeconds = totalListeningSeconds
        self.playsByHour = playsByHour
        self.playsByWeekday = playsByWeekday
        self.firstEventAt = firstEventAt
        self.lastEventAt = lastEventAt
    }

    /// Builds aggregates from events. Duplicate identifiers are ignored, so
    /// calling this twice over an over-delivered batch yields identical results.
    public static func aggregate(
        _ events: [ListeningEvent],
        calendar: Calendar = ListeningAggregates.utcCalendar
    ) -> ListeningAggregates {
        var seen = Set<String>()
        let ordered = events
            .filter { seen.insert($0.id).inserted }
            .sorted { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt { return lhs.occurredAt < rhs.occurredAt }
                return lhs.id < rhs.id
            }

        var result = ListeningAggregates()
        for event in ordered {
            switch event.kind {
            case .songStarted:
                if let songID = event.songID {
                    result.playCounts[songID, default: 0] += 1
                }
                if let artistID = event.artistID {
                    result.artistPlayCounts[artistID, default: 0] += 1
                }
                let components = calendar.dateComponents([.hour, .weekday], from: event.occurredAt)
                if let hour = components.hour {
                    result.playsByHour[hour, default: 0] += 1
                }
                if let weekday = components.weekday {
                    result.playsByWeekday[weekday, default: 0] += 1
                }
                if let position = event.positionSeconds {
                    result.totalListeningSeconds += max(0, position)
                }
            case .songCompleted:
                if let songID = event.songID { result.completionCounts[songID, default: 0] += 1 }
                if let played = event.positionSeconds ?? event.durationSeconds {
                    result.totalListeningSeconds += max(0, played)
                }
            case .songSkipped:
                if let songID = event.songID { result.skipCounts[songID, default: 0] += 1 }
            case .songReplayed:
                if let songID = event.songID { result.replayCounts[songID, default: 0] += 1 }
            case .songFavorited:
                if let songID = event.songID { result.favoriteCounts[songID, default: 0] += 1 }
            default:
                break
            }
            result.firstEventAt = result.firstEventAt ?? event.occurredAt
            result.lastEventAt = event.occurredAt
        }
        return result
    }

    public static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }
}
