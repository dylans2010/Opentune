import Foundation

public enum BehaviorScope: String, Codable, Hashable, Sendable, CaseIterable {
    case track
    case artist
    case album
    case genre
}

/// One piece of preference evidence about a scope and key. `target` is the
/// direction in [-1, 1]; `weight` its strength. Unreliable evidence is
/// marked `reliable == false` and must not reach the negative learner.
public struct BehaviorSignal: Hashable, Sendable {
    public var scope: BehaviorScope
    public var key: String
    public var target: Double
    public var weight: Double
    public var reliable: Bool
    public var at: Date
    public var item: MusicItem
    public var reason: String

    public init(
        scope: BehaviorScope,
        key: String,
        target: Double,
        weight: Double,
        reliable: Bool = true,
        at: Date,
        item: MusicItem,
        reason: String
    ) {
        self.scope = scope
        self.key = key
        self.target = target.isFinite ? AffinityMath.clamp(target, -1, 1) : 0
        self.weight = weight.isFinite ? max(0, weight) : 0
        self.reliable = reliable
        self.at = at
        self.item = item
        self.reason = reason
    }
}

/// Interprets raw listening events into behavioural signals.
///
/// The rules deliberately refuse to over-read passive behaviour:
/// - A download is a weak signal (+0.2, weight 0.3), never a strong one.
/// - An automatic or queue selection teaches nothing by itself.
/// - A skip under 8 seconds (or under 8% completion) is treated as
///   accidental / queue navigation and ignored.
/// - A completed play only teaches at full strength when the user chose
///   the track; passive (automatic/queue/system) completions teach
///   nothing, and a recommendation-origin completion is discounted.
/// - A rejected recommendation is reliable negative evidence for the
///   artist and genre, not for the track alone.
public enum BehaviorSignalExtractor {
    public static let accidentalSkipSeconds = 8.0
    public static let accidentalSkipCompletion = 0.08

    /// Whether a skip carries no taste evidence: too early to judge, or
    /// navigation the app performed rather than the user.
    public static func isAccidentalSkip(_ event: ListeningEvent) -> Bool {
        guard event.kind == .skipped else { return false }
        return event.listenedSeconds < accidentalSkipSeconds
            || event.completionRatio < accidentalSkipCompletion
            || event.origin != .user
    }

    public static func signals(for event: ListeningEvent) -> [BehaviorSignal] {
        guard event.item.isTrack || event.kind == .artistSelected
            || event.kind == .albumSelected || event.kind == .genreSelected
        else { return [] }

        let item = event.item
        let at = event.occurredAt
        var result: [BehaviorSignal] = []

        func add(
            _ scope: BehaviorScope,
            key: String,
            target: Double,
            weight: Double,
            reliable: Bool = true,
            reason: String
        ) {
            guard !key.isEmpty else { return }
            result.append(
                BehaviorSignal(
                    scope: scope,
                    key: key,
                    target: target,
                    weight: weight,
                    reliable: reliable,
                    at: at,
                    item: item,
                    reason: reason
                )
            )
        }

        func addTrackAndContext(target: Double, weight: Double, reason: String) {
            add(.track, key: item.id, target: target, weight: weight, reason: reason)
            add(.artist, key: item.artistKey, target: target * 0.6, weight: weight, reason: reason)
            add(.genre, key: item.genreKey, target: target * 0.4, weight: weight, reason: reason)
            if item.albumKey.isEmpty == false {
                add(.album, key: item.albumKey, target: target * 0.5, weight: weight * 0.8, reason: reason)
            }
        }

        switch event.kind {
        case .playbackCompleted:
            // Only a completion the user chose teaches at full strength.
            // Radio/shuffle/queue playback and app-driven playback are
            // not the user's taste; a recommendation the user accepted
            // is real but discounted against an explicit choice.
            switch event.origin {
            case .user:
                addTrackAndContext(target: 1, weight: 1, reason: "completed")
            case .recommendation:
                addTrackAndContext(target: 0.5, weight: 0.4, reason: "completed-recommendation")
            case .automatic, .queue, .system:
                break
            }

        case .playbackAbandoned:
            if event.origin == .user && event.completionRatio >= 0.8 && event.listenedSeconds > 30 {
                addTrackAndContext(target: 0.8, weight: 0.7, reason: "listened-through")
            } else if event.origin == .recommendation && event.completionRatio >= 0.8
                        && event.listenedSeconds > 30 {
                addTrackAndContext(target: 0.4, weight: 0.35, reason: "listened-through-recommendation")
            } else if event.completionRatio <= 0.2 && event.listenedSeconds > 10
                        && event.origin == .user {
                addTrackAndContext(target: -0.6, weight: 0.5, reason: "abandoned-early")
            }

        case .skipped:
            let accidental = isAccidentalSkip(event)
            if !accidental {
                addTrackAndContext(target: -1, weight: 0.35, reason: "skipped")
            } else if event.origin == .user && event.listenedSeconds > 2 {
                add(.track, key: item.id, target: -0.2, weight: 0.1, reliable: false, reason: "early-skip")
            }

        case .favorited:
            addTrackAndContext(target: 1, weight: 2, reason: "favorited")
        case .unfavorited:
            addTrackAndContext(target: -1, weight: 1.2, reason: "unfavorited")

        case .addedToPlaylist:
            addTrackAndContext(target: 0.7, weight: 1, reason: "added-to-playlist")
        case .removedFromPlaylist:
            addTrackAndContext(target: -0.4, weight: 0.7, reason: "removed-from-playlist")

        case .downloaded:
            add(.track, key: item.id, target: 0.2, weight: 0.3, reason: "downloaded")
        case .downloadRemoved:
            add(.track, key: item.id, target: -0.2, weight: 0.3, reason: "download-removed")

        case .manualSelection:
            add(.track, key: item.id, target: 0.4, weight: 0.4, reason: "manual-selection")
            add(.artist, key: item.artistKey, target: 0.3, weight: 0.3, reason: "manual-selection")

        case .recommendedSelection, .recommendationAccepted:
            add(.track, key: item.id, target: 0.6, weight: 0.6, reason: "recommendation-accepted")
            add(.artist, key: item.artistKey, target: 0.4, weight: 0.5, reason: "recommendation-accepted")
            add(.genre, key: item.genreKey, target: 0.3, weight: 0.4, reason: "recommendation-accepted")

        case .recommendationRejected:
            add(.track, key: item.id, target: -0.7, weight: 1.0, reason: "recommendation-rejected")
            add(.artist, key: item.artistKey, target: -0.8, weight: 1.0, reason: "recommendation-rejected")
            add(.genre, key: item.genreKey, target: -0.5, weight: 0.6, reason: "recommendation-rejected")

        case .artistSelected:
            add(.artist, key: item.artistKey, target: 0.6, weight: 0.7, reason: "artist-selected")
        case .albumSelected:
            add(.album, key: item.albumKey, target: 0.6, weight: 0.6, reason: "album-selected")
            add(.artist, key: item.artistKey, target: 0.3, weight: 0.4, reason: "album-selected")
        case .genreSelected:
            add(.genre, key: item.genreKey, target: 0.5, weight: 0.5, reason: "genre-selected")

        case .searchResultSelected:
            add(.track, key: item.id, target: 0.5, weight: 0.6, reason: "search-selected")
            add(.artist, key: item.artistKey, target: 0.3, weight: 0.4, reason: "search-selected")

        case .playbackStarted, .playbackPaused, .playbackResumed, .automaticSelection,
             .recommendationIgnored, .searchPerformed, .playlistPlayed, .queueModified,
             .sessionStarted, .sessionEnded:
            break
        }
        return result
    }

    /// Only reliable negative signals may train the negative learner.
    public static func reliableNegativeSignals(for event: ListeningEvent) -> [BehaviorSignal] {
        signals(for: event).filter { $0.reliable && $0.target < 0 }
    }
}
