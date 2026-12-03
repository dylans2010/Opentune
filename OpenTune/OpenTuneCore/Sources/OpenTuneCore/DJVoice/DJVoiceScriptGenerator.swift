import Foundation

// MARK: - DJ voice script generator
//
// Pure, deterministic commentary-text builder. Every factual claim in a
// generated script comes from the inputs: the pick's reason text, the song's
// title/artist/album/release year, Music Memory aggregates (top artists and
// genres, plays and last-played for this song, via
// `DJEngine.elapsedText`), the listening mode title, and the hour of day.
// Nothing else is ever claimed: no artist bios, no chart positions, no
// statistics, no history that the inputs do not contain.
//
// Personality changes vocabulary, sentence length, greeting style and
// energy only — never the facts.
//
// Language honesty (v1): the templates below are English. A profile whose
// language is not English gets `nil` from `script(for:...)` rather than
// English commentary spoken through a non-English voice — the caller falls
// back to silence (or its no-voice path) instead of a wrong-language
// line. Localized templates are a later slice, not a silent substitution.
// Profile language always follows its voice, so this also means
// commentary only speaks for English voices in v1.

public enum DJVoiceScriptGenerator {

    public enum Context: Sendable {
        case sessionIntro
        case songIntro
        case artistDiscovery
        case favoriteSong
        case lateNight
        case energeticTransition
        case relaxedTransition
        case transition(from: Song?, to: Song)
        case sessionSummary
    }

    /// The only languages v1 commentary templates are written in.
    public static func supportsCommentaryLanguage(_ language: String) -> Bool {
        language == "en-US" || language == "en-GB"
    }

    /// Builds the commentary text for one moment, or `nil` when the
    /// profile says to stay silent here: frequency `.off`, the context's
    /// category disabled, the session greeting/summary switched off, a
    /// non-English profile language, or a required input missing (for
    /// example a song intro with no pick).
    public static func script(
        for pick: DJPick?,
        context: Context,
        profile: DJVoiceProfile,
        memory: MusicMemorySnapshot,
        mode: DJListeningMode,
        now: Date
    ) -> String? {
        guard profile.commentaryFrequency != .off else { return nil }
        guard supportsCommentaryLanguage(profile.language) else { return nil }
        guard categoryEnabled(for: context, profile: profile) else { return nil }
        guard frequencyAllows(context, profile: profile) else { return nil }

        let hour = Calendar.current.component(.hour, from: now)
        let maxSentences = maxSentenceCount(for: pick, profile: profile, memory: memory)
        let sentences: [String]
        switch context {
        case .sessionIntro:
            guard profile.sessionGreeting else { return nil }
            sentences = sessionIntroSentences(profile: profile, memory: memory, mode: mode, hour: hour)
        case .songIntro:
            guard let pick else { return nil }
            sentences = songIntroSentences(pick: pick, profile: profile, memory: memory, now: now)
        case .artistDiscovery:
            guard let pick else { return nil }
            sentences = artistDiscoverySentences(pick: pick, profile: profile)
        case .favoriteSong:
            guard let pick else { return nil }
            sentences = favoriteSongSentences(pick: pick, profile: profile, memory: memory, now: now)
        case .lateNight:
            guard let pick else { return nil }
            sentences = lateNightSentences(pick: pick, profile: profile, memory: memory, now: now, hour: hour)
        case .energeticTransition:
            guard let pick else { return nil }
            sentences = transitionSentences(pick: pick, profile: profile, energetic: true)
        case .relaxedTransition:
            guard let pick else { return nil }
            sentences = transitionSentences(pick: pick, profile: profile, energetic: false)
        case .transition(let from, let to):
            sentences = songTransitionSentences(from: from, to: to, pick: pick, profile: profile)
        case .sessionSummary:
            guard profile.sessionSummary else { return nil }
            sentences = sessionSummarySentences(profile: profile, memory: memory, mode: mode)
        }
        let trimmed = Array(sentences.prefix(max(1, maxSentences)))
        guard !trimmed.isEmpty else { return nil }
        return trimmed.map { ensurePeriod($0) }.joined(separator: " ")
    }

    /// The fixed preview line used where a concrete script cannot be
    /// built (no pick, no memory). It contains no claims about the
    /// listener at all.
    public static func defaultPreviewScript() -> String {
        "Hey, welcome back to OpenTune. I've put together some music I think you're going to enjoy. Let's get into it."
    }

    /// Preview text for a scenario, for settings UI. Takes real inputs
    /// where the caller has them (via `script(for:...)`); otherwise falls
    /// back to clearly generic template copy that contains no invented
    /// facts about the listener — a late-night preview references the time
    /// of day, never fake listening stats. Preview text is never spoken
    /// as real commentary.
    public static func previewScript(
        for context: Context,
        profile: DJVoiceProfile,
        pick: DJPick? = nil,
        memory: MusicMemorySnapshot = .empty,
        mode: DJListeningMode = .forYou,
        now: Date = Date()
    ) -> String {
        if let real = script(for: pick, context: context, profile: profile, memory: memory, mode: mode, now: now) {
            return real
        }
        let hour = Calendar.current.component(.hour, from: now)
        switch context {
        case .sessionIntro:
            return defaultPreviewScript()
        case .songIntro:
            return "Up next is a song picked for you."
        case .artistDiscovery:
            return "Here's an artist you haven't heard before."
        case .favoriteSong:
            return "Here's one of your favorites."
        case .lateNight:
            return isLateNight(hour: hour)
                ? "It's late, so let's keep this one mellow."
                : "Winding down with something mellow."
        case .energeticTransition:
            return "Picking up the energy from here."
        case .relaxedTransition:
            return "Easing into something calmer."
        case .transition:
            return "Moving on to the next song."
        case .sessionSummary:
            return "That wraps up your session. Thanks for listening."
        }
    }

    // MARK: - Gating

    private static func categoryEnabled(for context: Context, profile: DJVoiceProfile) -> Bool {
        let enabled = profile.enabledCategories
        switch context {
        case .sessionIntro:
            return enabled.contains(.sessionGreeting)
        case .songIntro:
            return enabled.contains(.songIntro)
        case .artistDiscovery:
            return enabled.contains(.artistIntro) || enabled.contains(.discovery)
        case .favoriteSong:
            return enabled.contains(.forgottenFavorite) || enabled.contains(.songIntro)
        case .lateNight:
            return enabled.contains(.timeOfDay)
        case .energeticTransition, .relaxedTransition:
            return enabled.contains(.moodTransition)
        case .transition(let from, let to):
            if let fromGenre = from?.genre, let toGenre = to.genre,
               MusicMemorySnapshot.key(fromGenre) != MusicMemorySnapshot.key(toGenre) {
                return enabled.contains(.genreTransition)
            }
            return enabled.contains(.moodTransition)
        case .sessionSummary:
            return enabled.contains(.sessionSummary)
        }
    }

    /// `.minimal` frequency speaks only for greetings, summaries and
    /// favorites — never for plain song intros or transitions.
    private static func frequencyAllows(_ context: Context, profile: DJVoiceProfile) -> Bool {
        guard profile.commentaryFrequency == .minimal else { return true }
        switch context {
        case .sessionIntro, .sessionSummary, .favoriteSong:
            return true
        case .songIntro, .artistDiscovery, .lateNight, .energeticTransition, .relaxedTransition, .transition:
            return false
        }
    }

    /// Maximum sentences for this script. Brief is one short sentence,
    /// standard one or two, detailed two or three. Adaptive is brief when
    /// the song is short or unknown to the listener, standard otherwise.
    /// Custom instructions are style guidance only: a request for brief
    /// wording caps the length, a request for detail never exceeds the
    /// profile's own length setting.
    private static func maxSentenceCount(for pick: DJPick?, profile: DJVoiceProfile, memory: MusicMemorySnapshot) -> Int {
        let base: Int
        switch profile.commentaryLength {
        case .brief:
            base = 1
        case .standard:
            base = 2
        case .detailed:
            base = 3
        case .adaptive:
            if let pick {
                let track = memory.tracks[pick.song.videoId]
                base = (pick.isNew || track == nil || isShortSong(pick.song)) ? 1 : 2
            } else {
                base = 1
            }
        }
        let instructions = profile.customInstructions.lowercased()
        if instructions.contains("brief") || instructions.contains("short") {
            return min(base, 1)
        }
        return base
    }

    /// A song is "short" for adaptive length when its duration text
    /// parses to under two minutes. Unparseable durations are not short.
    private static func isShortSong(_ song: Song) -> Bool {
        guard let text = song.durationText else { return false }
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, parts[0] >= 0, parts[1] >= 0, parts[1] < 60 else { return false }
        return parts[0] * 60 + parts[1] < 120
    }

    // MARK: - Sentence builders

    private static func isLateNight(hour: Int) -> Bool {
        hour >= 22 || hour < 5
    }

    private static func greeting(forHour hour: Int) -> String {
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        case 17..<22: return "Good evening"
        default: return "Good evening"
        }
    }

    private static func songLine(_ song: Song) -> String {
        var line = "“\(song.title)” by \(song.artist)"
        if let album = song.albumName, !album.isEmpty {
            if let year = song.releaseYear {
                line += ", from \(album) (\(year))"
            } else {
                line += ", from \(album)"
            }
        } else if let year = song.releaseYear {
            line += " (\(year))"
        }
        return line
    }

    /// The pick's reason text, verbatim — it is the one honest sentence
    /// about why this song was chosen.
    private static func reasonSentence(_ pick: DJPick) -> String? {
        let text = pick.reason.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return text
    }

    /// Memory facts about this song: play count, liked state and when it
    /// was last played. Returns nothing when the listener has no history
    /// with the song.
    private static func memorySentence(_ pick: DJPick, memory: MusicMemorySnapshot, now: Date) -> String? {
        guard let track = memory.tracks[pick.song.videoId], track.plays > 0 else { return nil }
        if track.isLiked {
            return "You liked this one"
        }
        if track.completions >= 3 {
            return "You have played this one through \(track.completions) times"
        }
        if track.plays == 1 {
            return "You last played this \(DJEngine.elapsedText(since: track.lastPlayedAt, now: now)) ago"
        }
        return "You have played this \(track.plays) times"
    }

    private static func sessionIntroSentences(
        profile: DJVoiceProfile, memory: MusicMemorySnapshot, mode: DJListeningMode, hour: Int
    ) -> [String] {
        var sentences: [String] = []
        switch profile.personality {
        case .energetic, .enthusiastic:
            sentences.append("\(greeting(forHour: hour)) — let's get into it")
        case .relaxed, .lateNight:
            sentences.append("\(greeting(forHour: hour)). Let's take it easy")
        case .radioHost:
            sentences.append("\(greeting(forHour: hour)), and welcome to OpenTune")
        case .minimal:
            break
        case .humorous:
            sentences.append("\(greeting(forHour: hour)) — the DJ is in")
        default:
            sentences.append("\(greeting(forHour: hour)), welcome back to OpenTune")
        }
        sentences.append("This is your \(mode.title) session")
        let artists = memory.topArtists(limit: 2)
        if artists.count == 2 {
            sentences.append("With plenty from \(artists[0]) and \(artists[1])")
        } else if artists.count == 1 {
            sentences.append("With plenty from \(artists[0])")
        }
        return sentences
    }

    private static func songIntroSentences(
        pick: DJPick, profile: DJVoiceProfile, memory: MusicMemorySnapshot, now: Date
    ) -> [String] {
        let song = pick.song
        var sentences: [String] = []
        let lead: String
        switch profile.personality {
        case .energetic, .enthusiastic:
            lead = "Up next, let's go with \(songLine(song))"
        case .relaxed, .lateNight:
            lead = "Up next, \(songLine(song))"
        case .radioHost:
            lead = "Coming up, \(songLine(song))"
        case .minimal:
            lead = songLine(song)
        case .humorous:
            lead = "Here's \(songLine(song))"
        case .discovery:
            lead = pick.isNew ? "Something new for you: \(songLine(song))" : "Up next is \(songLine(song))"
        default:
            lead = "Up next is \(songLine(song))"
        }
        sentences.append(lead)
        if let reason = reasonSentence(pick) {
            sentences.append(reason)
        }
        if let memory = memorySentence(pick, memory: memory, now: now) {
            sentences.append(memory)
        }
        return sentences
    }

    private static func artistDiscoverySentences(pick: DJPick, profile: DJVoiceProfile) -> [String] {
        let song = pick.song
        var sentences: [String] = []
        if pick.isNew {
            switch profile.personality {
            case .energetic, .enthusiastic:
                sentences.append("Here's a new one for you: \(songLine(song))")
            case .discovery:
                sentences.append("You haven't heard this artist before — \(songLine(song))")
            case .minimal:
                sentences.append(songLine(song))
            default:
                sentences.append("Something you haven't heard before: \(songLine(song))")
            }
        } else {
            sentences.append("Up next is \(songLine(song))")
        }
        if let reason = reasonSentence(pick) {
            sentences.append(reason)
        }
        return sentences
    }

    private static func favoriteSongSentences(
        pick: DJPick, profile: DJVoiceProfile, memory: MusicMemorySnapshot, now: Date
    ) -> [String] {
        let song = pick.song
        var sentences: [String] = []
        let track = memory.tracks[song.videoId]
        if let track, track.plays > 0 {
            let elapsed = DJEngine.elapsedText(since: track.lastPlayedAt, now: now)
            switch profile.personality {
            case .energetic, .enthusiastic:
                sentences.append("Back to a favorite: \(songLine(song)) — not played in \(elapsed)")
            case .minimal:
                sentences.append("\(songLine(song)) — not played in \(elapsed)")
            default:
                sentences.append("Here's a favorite you haven't played in \(elapsed): \(songLine(song))")
            }
        } else {
            sentences.append("Here's one of your favorites: \(songLine(song))")
        }
        if let memory = memorySentence(pick, memory: memory, now: now) {
            sentences.append(memory)
        }
        return sentences
    }

    private static func lateNightSentences(
        pick: DJPick, profile: DJVoiceProfile, memory: MusicMemorySnapshot, now: Date, hour: Int
    ) -> [String] {
        // The time-of-day claim follows the actual hour, never the
        // context name: a late-night context during the day does not
        // pretend it is night.
        var sentences: [String] = []
        if isLateNight(hour: hour) {
            sentences.append("It's late, so let's keep this one mellow")
        } else {
            sentences.append("Winding down with \(songLine(pick.song))")
            return sentences
        }
        sentences.append(songLine(pick.song))
        if let memory = memorySentence(pick, memory: memory, now: now) {
            sentences.append(memory)
        }
        return sentences
    }

    private static func transitionSentences(pick: DJPick, profile: DJVoiceProfile, energetic: Bool) -> [String] {
        let song = pick.song
        var sentences: [String] = []
        if energetic {
            switch profile.personality {
            case .minimal:
                sentences.append(songLine(song))
            case .radioHost:
                sentences.append("Turning it up with \(songLine(song))")
            default:
                sentences.append("Picking up the energy with \(songLine(song))")
            }
        } else {
            switch profile.personality {
            case .minimal:
                sentences.append(songLine(song))
            case .radioHost:
                sentences.append("Easing into \(songLine(song))")
            default:
                sentences.append("Easing into something calmer with \(songLine(song))")
            }
        }
        if let reason = reasonSentence(pick) {
            sentences.append(reason)
        }
        return sentences
    }

    private static func songTransitionSentences(
        from: Song?, to: Song, pick: DJPick?, profile: DJVoiceProfile
    ) -> [String] {
        var sentences: [String] = []
        if let from {
            sentences.append("From \(songLine(from)) to \(songLine(to))")
            if let fromGenre = from.genre, let toGenre = to.genre,
               !fromGenre.isEmpty, !toGenre.isEmpty,
               MusicMemorySnapshot.key(fromGenre) != MusicMemorySnapshot.key(toGenre) {
                sentences.append("Switching from \(fromGenre) to \(toGenre)")
            }
        } else {
            sentences.append("Moving on to \(songLine(to))")
        }
        if let pick, let reason = reasonSentence(pick) {
            sentences.append(reason)
        }
        return sentences
    }

    private static func sessionSummarySentences(
        profile: DJVoiceProfile, memory: MusicMemorySnapshot, mode: DJListeningMode
    ) -> [String] {
        var sentences: [String] = ["That wraps up your \(mode.title) session"]
        let artists = memory.topArtists(limit: 2)
        if artists.count == 2 {
            sentences.append("With plenty from \(artists[0]) and \(artists[1])")
        } else if artists.count == 1 {
            sentences.append("With plenty from \(artists[0])")
        }
        if memory.totalPlays > 0 {
            sentences.append("You have \(memory.totalPlays) plays in your history so far")
        }
        switch profile.personality {
        case .minimal:
            break
        case .radioHost:
            sentences.append("Thanks for listening to OpenTune")
        default:
            sentences.append("Thanks for listening")
        }
        return sentences
    }

    private static func ensurePeriod(_ sentence: String) -> String {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if trimmed.hasSuffix(".") || trimmed.hasSuffix("!") || trimmed.hasSuffix("?") { return trimmed }
        return trimmed + "."
    }
}
