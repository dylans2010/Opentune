import Foundation

public enum ListeningEventKind: String, Codable, Hashable, Sendable, CaseIterable {
    case playbackStarted
    case playbackPaused
    case playbackResumed
    case playbackCompleted
    case playbackAbandoned
    case skipped
    case manualSelection
    case automaticSelection
    case recommendedSelection
    case recommendationAccepted
    case recommendationIgnored
    case recommendationRejected
    case favorited
    case unfavorited
    case addedToPlaylist
    case removedFromPlaylist
    case artistSelected
    case albumSelected
    case genreSelected
    case searchPerformed
    case searchResultSelected
    case playlistPlayed
    case downloaded
    case downloadRemoved
    case queueModified
    case sessionStarted
    case sessionEnded

    public var carriesPreference: Bool {
        switch self {
        case .playbackCompleted, .playbackAbandoned, .skipped, .favorited, .unfavorited,
             .addedToPlaylist, .removedFromPlaylist, .artistSelected, .albumSelected,
             .genreSelected, .searchResultSelected, .recommendationAccepted,
             .recommendationRejected, .manualSelection, .recommendedSelection:
            return true
        case .playbackStarted, .playbackPaused, .playbackResumed, .automaticSelection,
             .recommendationIgnored, .searchPerformed, .playlistPlayed, .downloaded,
             .downloadRemoved, .queueModified, .sessionStarted, .sessionEnded:
            return false
        }
    }
}

public enum ListeningEventOrigin: String, Codable, Hashable, Sendable, CaseIterable {
    case user
    case automatic
    case recommendation
    case queue
    case system
}

public struct ListeningEvent: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var kind: ListeningEventKind
    public var item: MusicItem
    public var origin: ListeningEventOrigin
    public var occurredAt: Date
    public var listenedSeconds: Double
    public var playbackPositionSeconds: Double
    public var completionRatio: Double
    public var recommendationID: String?
    public var sessionID: UUID
    public var source: ListeningSource
    public var isOffline: Bool
    /// Number of times the listener scrubbed forward during the track.
    public var seekForwardCount: Int?
    /// Number of times the listener scrubbed backward to re-hear part of the track.
    public var seekBackCount: Int?
    /// Number of times playback was paused and resumed within the track.
    public var pauseCount: Int?
    /// Playback speed used for the track; nil means normal speed.
    public var playbackSpeed: Double?
    /// True when the track started again shortly after its previous session ended.
    public var isRepeatReplay: Bool?

    public init(
        id: UUID = UUID(),
        kind: ListeningEventKind,
        item: MusicItem,
        origin: ListeningEventOrigin = .user,
        occurredAt: Date = Date(),
        listenedSeconds: Double = 0,
        playbackPositionSeconds: Double = 0,
        completionRatio: Double? = nil,
        recommendationID: String? = nil,
        sessionID: UUID = UUID(),
        source: ListeningSource = .library,
        isOffline: Bool = false,
        seekForwardCount: Int? = nil,
        seekBackCount: Int? = nil,
        pauseCount: Int? = nil,
        playbackSpeed: Double? = nil,
        isRepeatReplay: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.item = item
        self.origin = origin
        self.occurredAt = occurredAt
        self.listenedSeconds = listenedSeconds.isFinite ? max(0, listenedSeconds) : 0
        self.playbackPositionSeconds = playbackPositionSeconds.isFinite ? max(0, playbackPositionSeconds) : 0
        let duration = item.durationSeconds
        let derived = duration > 0 ? min(1, self.listenedSeconds / duration) : 0
        let ratio = completionRatio ?? derived
        self.completionRatio = ratio.isFinite ? min(max(ratio, 0), 1) : 0
        self.recommendationID = recommendationID
        self.sessionID = sessionID
        self.source = source
        self.isOffline = isOffline
        self.seekForwardCount = seekForwardCount
        self.seekBackCount = seekBackCount
        self.pauseCount = pauseCount
        self.playbackSpeed = playbackSpeed
        self.isRepeatReplay = isRepeatReplay
    }

    public static func completed(
        item: MusicItem,
        origin: ListeningEventOrigin = .user,
        source: ListeningSource = .library,
        sessionID: UUID = UUID(),
        recommendationID: String? = nil,
        at date: Date = Date()
    ) -> ListeningEvent {
        ListeningEvent(
            kind: .playbackCompleted,
            item: item,
            origin: origin,
            occurredAt: date,
            listenedSeconds: item.durationSeconds,
            playbackPositionSeconds: item.durationSeconds,
            completionRatio: 1,
            recommendationID: recommendationID,
            sessionID: sessionID,
            source: source
        )
    }

    public static func skipped(
        item: MusicItem,
        at position: Double,
        origin: ListeningEventOrigin = .user,
        source: ListeningSource = .library,
        sessionID: UUID = UUID(),
        at date: Date = Date()
    ) -> ListeningEvent {
        ListeningEvent(
            kind: .skipped,
            item: item,
            origin: origin,
            occurredAt: date,
            listenedSeconds: position,
            playbackPositionSeconds: position,
            recommendationID: nil,
            sessionID: sessionID,
            source: source
        )
    }
}
