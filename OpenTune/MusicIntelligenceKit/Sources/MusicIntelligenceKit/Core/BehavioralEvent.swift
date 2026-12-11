import Foundation

/// The complete behavioural vocabulary. Every case is a meaningful music
/// interaction or a playback fact Listenify already knows.
public enum MIEventKind: String, Codable, Sendable, CaseIterable {
    // Playback
    case playbackStarted
    case playbackCompleted
    case playbackSkippedEarly
    case playbackSkippedLate
    case playbackPaused
    case playbackResumed
    case seekForward
    case seekBackward
    case sectionRepeated
    case playbackInterrupted
    case playbackFailed
    case playbackStopped
    case replayImmediate
    case repeatModeChanged
    case shuffleModeChanged
    case smartShuffleAccepted

    // Search
    case searchSubmitted
    case searchRefined
    case searchAbandoned
    case searchResultSelected
    case searchResultPlayed
    case searchResultSaved

    // Micro-interaction
    case itemOpened
    case artistOpened
    case albumOpened
    case playlistOpened
    case lyricsOpened
    case nowPlayingExpanded
    case recommendationExposed
    case recommendationSelected
    case recommendationIgnored
    case recommendationDismissed
    case queueOpened

    // Library and feedback
    case liked
    case unliked
    case queued
    case dequeued
    case reordered
    case libraryAdded
    case libraryRemoved
    case playlistCreated
    case playlistEdited
    case downloaded
    case downloadRemoved

    // Deeper activity. Each case is a real interaction the app already knows
    // about; none of them carries text, location or a device identifier.
    case searchSuggestionAccepted
    case searchFilterApplied
    case searchResultPreviewed
    case homeSectionOpened
    case artistFollowed
    case artistUnfollowed
    case albumSaved
    case albumUnsaved
    case playlistFollowed
    case playlistUnfollowed
    case songShared
    case songHidden
    case songUnhidden
    case lyricsScrolled
    case sleepTimerSet
    case equalizerChanged
    case crossfadeChanged
    case playbackSpeedChanged
    case djModeSelected
    case djSteered
    case djSessionStarted
    case djSessionEnded
    case moodSelected
    case widgetOpened
    case carPlayStarted
    case outputRouteChanged
    case offlineModeStarted
    case queueCleared
    case recommendationRefreshed
    case recommendationSaved
    case trackRestarted

    // Privacy
    case privateSessionStarted
    case privateSessionEnded
}

/// A strongly typed, versioned behavioural event.
///
/// The struct deliberately cannot carry credentials, tokens, free-form notes,
/// device identifiers or precise location: there is no field for them, and
/// `MIRedaction` scrubs the only free-text field (the search query).
public struct MIEvent: Codable, Sendable, Identifiable, Hashable {
    public static let schemaVersion = 1

    public var id: UUID
    public var kind: MIEventKind
    public var at: Date
    public var sessionID: UUID?
    public var itemID: String?
    public var artistKey: String?
    public var albumID: String?
    public var playlistID: String?
    public var genreKey: String?
    public var releaseYear: Int?
    /// Where the interaction happened: "home", "search", "player", "dj"…
    public var surface: String?
    /// Where playback came from: "search", "library", "dj", "queue", "siri".
    public var origin: String?
    public var position: Int?
    public var durationMs: Int64?
    public var strength: Double
    public var confidence: Double
    public var context: MIContext
    /// Normalised, truncated search text. Nil for every other event kind.
    public var query: String?
    public var schemaVersion: Int

    public init(
        id: UUID = UUID(),
        kind: MIEventKind,
        at: Date = Date(),
        sessionID: UUID? = nil,
        itemID: String? = nil,
        artistKey: String? = nil,
        albumID: String? = nil,
        playlistID: String? = nil,
        genreKey: String? = nil,
        releaseYear: Int? = nil,
        surface: String? = nil,
        origin: String? = nil,
        position: Int? = nil,
        durationMs: Int64? = nil,
        strength: Double = 0.5,
        confidence: Double = 1,
        context: MIContext = .now(),
        query: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.at = at
        self.sessionID = sessionID
        self.itemID = itemID.map { String($0.prefix(200)) }
        self.artistKey = artistKey.map { String($0.prefix(200)) }
        self.albumID = albumID.map { String($0.prefix(200)) }
        self.playlistID = playlistID.map { String($0.prefix(200)) }
        self.genreKey = genreKey.map { String($0.prefix(120)) }
        self.releaseYear = releaseYear
        self.surface = surface.map { String($0.prefix(40)) }
        self.origin = origin.map { String($0.prefix(40)) }
        self.position = position
        self.durationMs = durationMs
        self.strength = min(1, max(0, strength))
        self.confidence = min(1, max(0, confidence))
        self.context = context
        self.query = query.flatMap(MIRedaction.sanitizeQuery)
        self.schemaVersion = Self.schemaVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(MIEventKind.self, forKey: .kind)
        at = try c.decodeIfPresent(Date.self, forKey: .at) ?? Date()
        sessionID = try c.decodeIfPresent(UUID.self, forKey: .sessionID)
        itemID = try c.decodeIfPresent(String.self, forKey: .itemID)
        artistKey = try c.decodeIfPresent(String.self, forKey: .artistKey)
        albumID = try c.decodeIfPresent(String.self, forKey: .albumID)
        playlistID = try c.decodeIfPresent(String.self, forKey: .playlistID)
        genreKey = try c.decodeIfPresent(String.self, forKey: .genreKey)
        releaseYear = try c.decodeIfPresent(Int.self, forKey: .releaseYear)
        surface = try c.decodeIfPresent(String.self, forKey: .surface)
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
        position = try c.decodeIfPresent(Int.self, forKey: .position)
        durationMs = try c.decodeIfPresent(Int64.self, forKey: .durationMs)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? 0.5
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 1
        context = try c.decodeIfPresent(MIContext.self, forKey: .context) ?? MIContext()
        query = try c.decodeIfPresent(String.self, forKey: .query)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.schemaVersion
    }

    /// True when the event may teach anything at all.
    public var isLearnable: Bool {
        confidence > 0 && !context.isPrivateSession && kind != .privateSessionStarted && kind != .privateSessionEnded
    }

    /// Playback interruptions, failures and app terminations are facts, not taste.
    public var isTechnicalInterruption: Bool {
        kind == .playbackInterrupted || kind == .playbackFailed
    }

    /// Reward in [0, 1] for preference learning. Nil means "no taste signal".
    public var reward: Double? {
        if isTechnicalInterruption { return nil }
        switch kind {
        case .playbackCompleted: return 1
        case .playbackSkippedEarly: return 0.1
        case .playbackSkippedLate: return 0.35
        case .playbackStarted: return 0.45
        case .replayImmediate, .sectionRepeated: return 0.95
        case .liked, .libraryAdded, .downloaded: return 1
        case .unliked, .libraryRemoved: return 0.05
        case .recommendationSelected, .searchResultPlayed, .searchResultSaved: return 0.8
        case .recommendationDismissed: return 0.1
        case .recommendationIgnored: return 0.3
        case .artistFollowed, .albumSaved, .trackRestarted: return 0.9
        case .recommendationSaved: return 0.85
        case .playlistFollowed, .songShared: return 0.7
        case .searchSuggestionAccepted: return 0.55
        case .songHidden, .artistUnfollowed, .albumUnsaved, .playlistUnfollowed: return 0.05
        case .playbackInterrupted, .playbackFailed: return nil
        case .searchResultSelected: return 0.75
        case .recommendationExposed, .searchSubmitted, .searchRefined, .searchAbandoned,
             .itemOpened, .artistOpened, .albumOpened, .playlistOpened, .lyricsOpened,
             .nowPlayingExpanded, .queued, .dequeued, .reordered, .playlistCreated,
             .playlistEdited, .downloadRemoved, .repeatModeChanged, .shuffleModeChanged,
             .smartShuffleAccepted, .seekForward, .seekBackward, .playbackPaused,
             .playbackResumed, .playbackStopped, .queueOpened, .privateSessionStarted,
             .privateSessionEnded, .searchFilterApplied, .searchResultPreviewed,
             .homeSectionOpened, .lyricsScrolled, .sleepTimerSet, .equalizerChanged,
             .crossfadeChanged, .playbackSpeedChanged, .djModeSelected, .djSteered,
             .djSessionStarted, .djSessionEnded, .moodSelected, .widgetOpened,
             .carPlayStarted, .outputRouteChanged, .offlineModeStarted, .queueCleared,
             .recommendationRefreshed, .songUnhidden:
            return nil
        }
    }

    public var isNegative: Bool {
        if isTechnicalInterruption { return false }
        switch kind {
        case .recommendationDismissed, .unliked, .libraryRemoved, .downloadRemoved: return true
        case .songHidden, .artistUnfollowed, .albumUnsaved, .playlistUnfollowed: return true
        case .playbackSkippedEarly: return true
        default: return false
        }
    }

    public func with(context: MIContext) -> MIEvent {
        var copy = self
        copy.context = context
        return copy
    }

    public func with(session: UUID) -> MIEvent {
        var copy = self
        copy.sessionID = session
        return copy
    }
}

public enum MIRedaction {
    /// Keeps a search query useful for personalisation while removing text that
    /// looks like personal data (addresses, links, long numbers, credentials).
    public static func sanitizeQuery(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        text = text.unicodeScalars
            .filter { scalar in
                !CharacterSet.controlCharacters.contains(scalar) && scalar.value != 0x2028 && scalar.value != 0x2029
            }
            .map(String.init)
            .joined()
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        text = collapsed
        if text.count > 120 { text = String(text.prefix(120)) }

        let lower = text.lowercased()
        let blockedMarkers = ["@", "http://", "https://", "www.", "password", "passcode", "token", "api key"]
        if blockedMarkers.contains(where: { lower.contains($0) }) { return nil }

        let tokens = text.split(separator: " ").map(String.init)
        guard !tokens.contains(where: isLongNumber) else { return nil }
        // Phone-like strings split across spaces: many digits, almost no letters.
        let digits = text.filter(\.isNumber).count
        let letters = text.filter(\.isLetter).count
        if digits >= 9, letters < 3 { return nil }
        guard text.count >= 2 else { return nil }
        return text
    }

    private static func isLongNumber(_ token: String) -> Bool {
        let digits = token.filter(\.isNumber)
        guard digits.count >= 7 else { return false }
        let letters = token.filter(\.isLetter)
        if !letters.isEmpty { return false }
        let separators = token.filter { $0 == "-" || $0 == " " || $0 == "(" || $0 == ")" || $0 == "+" }
        return digits.count >= separators.count + 7
    }
}

extension MIEvent {
    public static func playback(
        _ kind: MIEventKind, item: MIMusicItem, at: Date = Date(), session: UUID? = nil,
        surface: String? = nil, origin: String? = nil, listened: Double = 0,
        durationMs: Int64 = 0, context: MIContext = .now()
    ) -> MIEvent {
        MIEvent(
            kind: kind, at: at, sessionID: session, itemID: item.id, artistKey: item.artistKey,
            albumID: item.albumID, genreKey: item.genreKey, releaseYear: item.releaseYear,
            surface: surface, origin: origin, durationMs: durationMs, strength: listened,
            confidence: kind == .playbackInterrupted || kind == .playbackFailed ? 0 : 1,
            context: context
        )
    }

    public static func search(
        _ kind: MIEventKind, query: String, at: Date = Date(), surface: String = "search",
        context: MIContext = .now()
    ) -> MIEvent {
        MIEvent(kind: kind, at: at, surface: surface, strength: 0.6, context: context, query: query)
    }

    public static func interaction(
        _ kind: MIEventKind, item: MIMusicItem? = nil, at: Date = Date(),
        surface: String? = nil, strength: Double = 0.5, context: MIContext = .now()
    ) -> MIEvent {
        MIEvent(
            kind: kind, at: at, itemID: item?.id, artistKey: item?.artistKey,
            albumID: item?.albumID, genreKey: item?.genreKey,
            releaseYear: item?.releaseYear, surface: surface, strength: strength, context: context
        )
    }
}
