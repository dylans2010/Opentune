import Foundation

/// One track inside a generation session: the song plus session-local state
/// (lock, feedback). Locked tracks survive every refinement.
public struct MIESessionTrack: Hashable, Sendable, Codable {
    public var song: Song
    public var locked: Bool
    public var feedback: [String]

    public init(song: Song, locked: Bool = false, feedback: [String] = []) {
        self.song = song
        self.locked = locked
        self.feedback = feedback
    }
}

/// A persistent generation session: the interpreted intent, ordered tracks,
/// locks, feedback and undo history. Follow-up commands mutate the intent
/// through `MIERefinementParser` and the coordinator re-runs only the affected
/// pipeline stages — mandatory constraints are preserved unless the command
/// explicitly changes them.
public actor MIEGenerationSession {
    public let id: String
    public private(set) var intent: MIEGenerationIntent
    public private(set) var tracks: [MIESessionTrack]
    public private(set) var title: String
    public private(set) var summary: String
    public private(set) var explanation: String
    public private(set) var usedFoundationModels: Bool
    public private(set) var createdAt: Date
    public private(set) var updatedAt: Date

    private var history: [Snapshot] = []
    private var feedbackLog: [(kind: String, songID: String, at: Date)] = []
    private let maxHistory = 30

    private struct Snapshot: Codable {
        var intent: MIEGenerationIntent
        var tracks: [MIESessionTrack]
        var title: String
        var summary: String
    }

    public init(
        id: String = UUID().uuidString,
        intent: MIEGenerationIntent,
        tracks: [MIESessionTrack] = [],
        title: String,
        summary: String,
        explanation: String = "",
        usedFoundationModels: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.intent = intent
        self.tracks = tracks
        self.title = title
        self.summary = summary
        self.explanation = explanation
        self.usedFoundationModels = usedFoundationModels
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    public var songs: [Song] { tracks.map(\.song) }
    public var lockedTracks: [MIESessionTrack] { tracks.filter(\.locked) }
    public var unlockedTracks: [MIESessionTrack] { tracks.filter { !$0.locked } }

    // MARK: - Snapshots / undo

    private func snapshot() {
        history.append(Snapshot(intent: intent, tracks: tracks, title: title, summary: summary))
        if history.count > maxHistory { history.removeFirst(history.count - maxHistory) }
    }

    /// Reverts the most recent change. Returns false when nothing to undo.
    @discardableResult
    public func undo() -> Bool {
        guard let last = history.popLast() else { return false }
        intent = last.intent
        tracks = last.tracks
        title = last.title
        summary = last.summary
        updatedAt = Date()
        return true
    }

    public var canUndo: Bool { !history.isEmpty }

    // MARK: - Track-level edits

    /// Replaces a track in place (used by single-track replacement).
    public func replaceTrack(videoId: String, with song: Song, at date: Date = Date()) -> Bool {
        snapshot()
        guard let index = tracks.firstIndex(where: { $0.song.videoId == videoId }) else { return false }
        tracks[index].song = song
        updatedAt = date
        return true
    }

    public func removeTrack(videoId: String, at date: Date = Date()) {
        snapshot()
        tracks.removeAll { $0.song.videoId == videoId }
        updatedAt = date
    }

    public func lockTrack(videoId: String, locked: Bool, at date: Date = Date()) {
        snapshot()
        guard let index = tracks.firstIndex(where: { $0.song.videoId == videoId }) else { return }
        tracks[index].locked = locked
        updatedAt = date
    }

    public func recordTrackFeedback(songID: String, kind: MIEFeedbackManager.Kind, at date: Date = Date()) {
        guard let index = tracks.firstIndex(where: { $0.song.videoId == songID }) else { return }
        if !tracks[index].feedback.contains(kind.rawValue) {
            tracks[index].feedback.append(kind.rawValue)
        }
        feedbackLog.append((kind.rawValue, songID, date))
        updatedAt = date
    }

    public func recordGenerationFeedback(_ kind: MIEFeedbackManager.Kind, at date: Date = Date()) {
        feedbackLog.append(("generation:" + kind.rawValue, "", date))
        updatedAt = date
    }

    /// Applies a whole new generation result (initial generate or full
    /// regeneration). Keeps locked tracks from the previous state when their
    /// constraints still hold — handled by the coordinator, which passes the
    /// merged track list.
    public func applyResult(
        intent: MIEGenerationIntent,
        tracks: [MIESessionTrack],
        title: String,
        summary: String,
        explanation: String,
        usedFoundationModels: Bool,
        at date: Date = Date()
    ) {
        snapshot()
        self.intent = intent
        self.tracks = tracks
        self.title = title
        self.summary = summary
        self.explanation = explanation
        self.usedFoundationModels = usedFoundationModels
        updatedAt = date
    }

    /// Replaces only the unlocked portion after a refinement.
    public func applyRefinedTracks(_ newTracks: [MIESessionTrack], intent: MIEGenerationIntent? = nil, at date: Date = Date()) {
        snapshot()
        if let intent { self.intent = intent }
        self.tracks = newTracks
        updatedAt = date
    }

    // MARK: - Result materialisation

    public func result() -> MIEGenerationResult {
        MIEGenerationResult(
            title: title,
            summary: summary,
            explanation: explanation,
            songs: songs,
            intent: intent,
            sessionID: id,
            usedFoundationModels: usedFoundationModels,
            note: nil
        )
    }
}

// MARK: - Refinement parsing

/// What a follow-up command asks the engine to do.
public enum MIERefinement: Sendable, Equatable {
    case makeLonger(additionalSongs: Int?)
    case setDuration(minutes: Int)
    case changeVibe(words: [String])
    case removePopular
    case moreLike(index: Int)
    case replaceLast(count: Int)
    case keepCurrentChangeRest
    case addOlderMusic
    case onlyCollaborations
    case removeHeard
    case calmBeginning
    case undo
    case addArtist(name: String)
    case excludeArtist(name: String)
    case removeArtist(name: String)
    case unknown
}

/// Parses conversational follow-ups into structured refinements. Deterministic
/// first; ambiguous commands return `.unknown` so the coordinator can ask the
/// interpreter or fall back to a soft re-generation.
public enum MIERefinementParser {
    public static func parse(_ command: String, session: MIEGenerationSession) -> MIERefinement {
        let lower = command.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lower.isEmpty else { return .unknown }

        if lower == "undo" || lower == "undo that" || lower == "revert" { return .undo }

        // Numeric song additions: "make it longer", "add another 20 songs", "20 more songs".
        if lower.contains("longer") || lower.contains("more songs") || lower.contains("add another") || lower.contains("extend") {
            if let n = firstNumber(in: lower), n > 0 { return .makeLonger(additionalSongs: n) }
            return .makeLonger(additionalSongs: nil)
        }
        if let n = firstNumber(in: lower), (lower.contains("more") || lower.contains("add")) && (lower.contains("song") || lower.contains("track")) {
            return .makeLonger(additionalSongs: n)
        }

        // Duration targets: "two hours long", "make it 90 minutes".
        if lower.contains("hour") || lower.contains("minute") {
            var minutes = 0
            if let h = numberBefore(lower, unit: "hour") { minutes += h * 60 }
            if let m = numberBefore(lower, unit: "minute") { minutes += m }
            if minutes > 0 { return .setDuration(minutes: minutes) }
        }

        if lower.contains("popular") || lower.contains("mainstream") || lower.contains("top hits") {
            if lower.contains("remove") || lower.contains("less") || lower.contains("fewer") || lower.contains("no") {
                return .removePopular
            }
        }
        if lower.contains("collaboration") || lower.contains("collabs") || lower.contains("only keep the collab") {
            return .onlyCollaborations
        }
        if lower.contains("already heard") || lower.contains("remove everything i've heard")
            || lower.contains("unplayed") || lower.contains("remove heard") {
            return .removeHeard
        }
        if lower.contains("calmer") || lower.contains("gentler") || lower.contains("softer") || lower.contains("beginning calmer") || lower.contains("start calmer") {
            return .calmBeginning
        }
        if lower.contains("older") || lower.contains("old school") || lower.contains("throwback") || lower.contains("classic") {
            return .addOlderMusic
        }
        if lower.contains("keep these") || lower.contains("keep the songs") || lower.contains("keep this") || lower.contains("but change the rest") {
            return .keepCurrentChangeRest
        }
        if lower.contains("replace the last") || lower.contains("last few") || lower.contains("last ") && lower.contains("replace") {
            if let n = numberBefore(lower, unit: "last"), n > 0 { return .replaceLast(count: min(n, 20)) }
            return .replaceLast(count: 5)
        }
        if lower.contains("more like") || lower.contains("songs like the") || lower.contains("like the ") {
            // "more like the third one" — positional reference.
            if let index = ordinalIndex(in: lower) { return .moreLike(index: index) }
            return .moreLike(index: -1)
        }
        if lower.contains("add") && lower.contains("artist") {
            if let name = artistNameAfterMarker(lower, markers: ["add", "include", "with", "artist"]) { return .addArtist(name: name) }
        }
        if (lower.contains("remove") || lower.contains("exclude") || lower.contains("without") || lower.contains("no more")) && lower.contains("artist") {
            if let name = artistNameAfterMarker(lower, markers: ["remove", "exclude", "without", "no more", "artist"]) {
                return .excludeArtist(name: name)
            }
        }
        if lower.contains("remove") && lower.contains("artist") == false {
            // "remove Drake" without the word artist — try artist-ish tail.
            if let name = artistNameAfterMarker(lower, markers: ["remove", "exclude", "without", "no more"]) {
                return .excludeArtist(name: name)
            }
        }

        // Generic vibe/mood change: "make it more emotional", "more upbeat".
        if lower.contains("more ") || lower.contains("less ") || lower.contains("make it") || lower.contains("make the") {
            let words = lower.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count > 2 }
            let vibeWords = words.filter { word in
                MIELexicon.moods.keys.contains { $0.contains(word) || word.contains($0) }
                    || MIELexicon.genres.keys.contains { $0.contains(word) || word.contains($0) }
                    || ["emotional", "upbeat", "calm", "dark", "happy", "sad", "chill", "energetic", "slow", "fast", "aggressive", "soft", "heavy", "light"].contains(word)
            }
            if !vibeWords.isEmpty { return .changeVibe(words: Array(vibeWords.prefix(4))) }
        }
        return .unknown
    }

    private static func firstNumber(in lower: String) -> Int? {
        if let match = lower.range(of: #"\d{1,3}"#, options: .regularExpression) {
            return Int(lower[match])
        }
        for (word, value) in [("twenty", 20), ("thirty", 30), ("forty", 40), ("fifty", 50), ("ten", 10), ("fifteen", 15), ("five", 5)] {
            if lower.contains(word) { return value }
        }
        return nil
    }

    private static func numberBefore(_ lower: String, unit: String) -> Int? {
        guard let range = lower.range(of: unit) else { return nil }
        let prefix = String(lower[..<range.lowerBound])
        let tokens = prefix.split(whereSeparator: { !$0.isNumber && !$0.isLetter }).map(String.init)
        guard let last = tokens.last else { return nil }
        if let n = Int(last) { return n }
        for (word, value) in [("two", 2), ("three", 3), ("four", 4), ("five", 5), ("ten", 10), ("twenty", 20)] {
            if prefix.contains(word) { return value }
        }
        return nil
    }

    private static func ordinalIndex(in lower: String) -> Int? {
        let ordinals: [(String, Int)] = [("first", 0), ("second", 1), ("third", 2), ("fourth", 3), ("fifth", 4), ("1st", 0), ("2nd", 1), ("3rd", 2), ("4th", 3), ("5th", 4)]
        for (word, index) in ordinals where lower.contains(word) { return index }
        return nil
    }

    private static func artistNameAfterMarker(_ lower: String, markers: [String]) -> String? {
        for marker in markers {
            guard let range = lower.range(of: marker) else { continue }
            var tail = String(lower[range.upperBound...])
            for stop in [" songs", " music", " tracks", " please", " too", " also"] {
                if let cut = tail.range(of: stop) { tail = String(tail[..<cut.lowerBound]) }
            }
            tail = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            if tail.count > 1, tail.count <= 60 { return tail }
        }
        return nil
    }
}
