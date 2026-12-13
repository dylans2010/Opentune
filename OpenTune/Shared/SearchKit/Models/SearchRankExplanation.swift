import Foundation

/// A single human-readable reason a result ranked where it did.
enum SearchRankReason: String, Codable, Hashable, Sendable, CaseIterable {
    case exactName
    case titleAndArtist
    case strongMetadata
    case tokenMatch
    case fuzzyMatch
    case semanticMatch
    case lyricMatch
    case providerTopPick
    case liked
    case inLibrary
    case downloaded
    case recentlyPlayed
    case frequentlyPlayed
    case pickedBefore

    var label: String {
        switch self {
        case .exactName: return "Exact name match"
        case .titleAndArtist: return "Title and artist match"
        case .strongMetadata: return "Strong metadata match"
        case .tokenMatch: return "Word match"
        case .fuzzyMatch: return "Close spelling match"
        case .semanticMatch: return "Meaning match"
        case .lyricMatch: return "Lyrics match"
        case .providerTopPick: return "Provider's top pick"
        case .liked: return "Liked"
        case .inLibrary: return "In your library"
        case .downloaded: return "Downloaded"
        case .recentlyPlayed: return "Played recently"
        case .frequentlyPlayed: return "Played often"
        case .pickedBefore: return "Picked before"
        }
    }
}

/// Per-result explanation: which signals lifted this result, in plain language.
struct SearchRankExplanation: Hashable, Sendable {
    /// How many days back a play still counts as "recent".
    static let recentPlayWindow: TimeInterval = 7 * 24 * 3600
    /// Play count at which a track counts as frequently played.
    static let frequentPlayThreshold = 5

    var resultID: String
    var reasons: [SearchRankReason]
    var summary: String

    var headline: String { reasons.first?.label ?? "Relevant result" }

    init(result: SearchRankedResult, now: Date = Date()) {
        resultID = result.id
        var reasons: [SearchRankReason] = []
        switch result.tier {
        case .verifiedEntity, .exactName:
            reasons.append(.exactName)
        case .titleAndArtist:
            reasons.append(.titleAndArtist)
        case .strongMetadata:
            reasons.append(.strongMetadata)
        case .prefixOrToken:
            reasons.append(.tokenMatch)
        case .fuzzy:
            reasons.append(.fuzzyMatch)
        case .semantic:
            reasons.append(.semanticMatch)
        case .weak:
            break
        }
        let candidate = result.candidate
        if candidate.providerMarkedTop { reasons.append(.providerTopPick) }
        if candidate.lyricSnippet != nil || (candidate.lyricMatchQuality ?? 0) > 0.6 {
            reasons.append(.lyricMatch)
        }
        if candidate.semanticScore != nil, !reasons.contains(.semanticMatch) {
            reasons.append(.semanticMatch)
        }
        let signals = candidate.signals
        if signals.isLiked { reasons.append(.liked) }
        if signals.isInLibrary { reasons.append(.inLibrary) }
        if signals.isDownloaded { reasons.append(.downloaded) }
        if signals.playCount >= SearchRankExplanation.frequentPlayThreshold {
            reasons.append(.frequentlyPlayed)
        }
        if let lastPlayed = signals.lastPlayedAt,
           now.timeIntervalSince(lastPlayed) < SearchRankExplanation.recentPlayWindow {
            reasons.append(.recentlyPlayed)
        }
        if signals.historySelections > 0 { reasons.append(.pickedBefore) }
        self.reasons = reasons
        summary = reasons.map(\.label).joined(separator: " • ")
    }
}
