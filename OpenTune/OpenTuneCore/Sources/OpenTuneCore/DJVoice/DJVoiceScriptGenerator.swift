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
// Language honesty: the templates live in
// `DJVoiceLocalizedTemplates`, one complete table per catalog language.
// A profile whose language has no table gets `nil` from
// `script(for:...)` rather than commentary in the wrong language — the
// caller falls back to silence (or its no-voice path) instead of a
// wrong-language line. Profile language always follows its voice, so
// commentary speaks in the voice's own language.
//
// Two inputs stay English-only and are omitted from non-English scripts
// rather than spoken as English through a non-English voice: the pick's
// reason text and `DJEngine.elapsedText`, both generated in English by
// `DJEngine`. Localizing those inputs belongs to the engine. Elapsed
// durations are recomputed from the raw dates with the per-language unit
// templates, and listening-mode names come from the localized mode-title
// table, so no English template string ever lands in a non-English
// script. Song titles, artist names, album names and genre names are
// data and pass through unchanged in every language.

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

    /// The languages commentary templates exist for: exactly the
    /// catalog languages (`DJVoiceCatalog.languages`). Anything else
    /// gets `nil` from `script(for:...)`, never a wrong-language line.
    public static func supportsCommentaryLanguage(_ language: String) -> Bool {
        DJVoiceCatalog.languages.contains(language)
    }

    /// Builds the commentary text for one moment, or `nil` when the
    /// profile says to stay silent here: frequency `.off`, the context's
    /// category disabled, the session greeting/summary switched off, an
    /// unsupported profile language, or a required input missing (for
    /// example a song intro with no pick).
    public static func script(
        for pick: DJPick?,
        context: Context,
        profile: DJVoiceProfile,
        memory: MusicMemorySnapshot,
        mode: DJListeningMode,
        now: Date,
        mandatoryHandoff: Bool = false
    ) -> String? {
        guard supportsCommentaryLanguage(profile.language) else { return nil }
        if !mandatoryHandoff {
            guard profile.commentaryFrequency != .off else { return nil }
            guard categoryEnabled(for: context, profile: profile) else { return nil }
            guard frequencyAllows(context, profile: profile) else { return nil }
        }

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
        return trimmed.map { ensurePeriod($0, language: profile.language) }.joined(separator: " ")
    }

    /// The fixed preview line used where a concrete script cannot be
    /// built (no pick, no memory). It contains no claims about the
    /// listener at all. The no-argument form keeps the v1 English line
    /// for existing callers; pass a language for the localized line.
    public static func defaultPreviewScript() -> String {
        defaultPreviewScript(language: "en-US")
    }

    /// The fixed preview line in the given language. An unknown
    /// language falls back to the English line — this is generic
    /// preview copy, never commentary, and never a substitution inside
    /// a real script.
    public static func defaultPreviewScript(language: String) -> String {
        DJVoiceLocalizedTemplates.templates(for: language)?.defaultPreview
            ?? "Hey, welcome back to OpenTune. I've put together some music I think you're going to enjoy. Let's get into it."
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
        let templates = DJVoiceLocalizedTemplates.templates(for: profile.language)
        switch context {
        case .sessionIntro:
            return defaultPreviewScript(language: profile.language)
        case .songIntro:
            return templates?.previewSongIntro ?? "Up next is a song picked for you."
        case .artistDiscovery:
            return templates?.previewArtistDiscovery ?? "Here's an artist you haven't heard before."
        case .favoriteSong:
            return templates?.previewFavorite ?? "Here's one of your favorites."
        case .lateNight:
            if isLateNight(hour: hour) {
                return templates?.previewLateNightLate ?? "It's late, so let's keep this one mellow."
            }
            return templates?.previewLateNightDay ?? "Winding down with something mellow."
        case .energeticTransition:
            return templates?.previewEnergetic ?? "Picking up the energy from here."
        case .relaxedTransition:
            return templates?.previewRelaxed ?? "Easing into something calmer."
        case .transition:
            return templates?.previewTransition ?? "Moving on to the next song."
        case .sessionSummary:
            return templates?.previewSummary ?? "That wraps up your session. Thanks for listening."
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
        if let templates = localizedTemplates(for: profile) {
            return localizedSessionIntroSentences(profile: profile, memory: memory, mode: mode, hour: hour, templates: templates)
        }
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
        if let templates = localizedTemplates(for: profile) {
            return localizedSongIntroSentences(pick: pick, profile: profile, memory: memory, now: now, templates: templates)
        }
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
        if let templates = localizedTemplates(for: profile) {
            return localizedArtistDiscoverySentences(pick: pick, profile: profile, templates: templates)
        }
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
        if let templates = localizedTemplates(for: profile) {
            return localizedFavoriteSongSentences(pick: pick, profile: profile, memory: memory, now: now, templates: templates)
        }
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
        if let templates = localizedTemplates(for: profile) {
            return localizedLateNightSentences(pick: pick, profile: profile, memory: memory, now: now, hour: hour, templates: templates)
        }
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
        if let templates = localizedTemplates(for: profile) {
            return localizedTransitionSentences(pick: pick, profile: profile, energetic: energetic, templates: templates)
        }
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
        if let templates = localizedTemplates(for: profile) {
            return localizedSongTransitionSentences(from: from, to: to, profile: profile, templates: templates)
        }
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
        if let templates = localizedTemplates(for: profile) {
            return localizedSessionSummarySentences(profile: profile, memory: memory, mode: mode, templates: templates)
        }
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

    // MARK: - Localized sentence builders
    //
    // Parallel to the English builders above, driven by the per-language
    // template table. Same inputs, same shape, same sentence cap — only
    // the wording changes. Two English-only inputs are omitted here on
    // purpose, never translated or substituted: the pick's reason text
    // (`DJReason.text` is generated in English by `DJEngine`) and
    // `DJEngine.elapsedText`. Elapsed durations are recomputed from the
    // raw dates with the table's unit templates, and mode names come
    // from the table's localized mode titles. A missing template for a
    // shape omits that sentence; the script still works from the song
    // line and the sentences that do exist.

    /// The template table for a non-English profile, or `nil` for
    /// English profiles (which keep the builders above) and for
    /// unsupported languages (which stay silent).
    private static func localizedTemplates(for profile: DJVoiceProfile) -> DJVoiceLanguageTemplates? {
        guard profile.language != "en-US", profile.language != "en-GB" else { return nil }
        return DJVoiceLocalizedTemplates.templates(for: profile.language)
    }

    private static func localizedSongLine(_ song: Song, templates: DJVoiceLanguageTemplates) -> String {
        let values: [String: String] = [
            "title": song.title,
            "artist": song.artist,
            "album": song.albumName ?? "",
            "year": song.releaseYear.map(String.init) ?? "",
        ]
        if let album = song.albumName, !album.isEmpty {
            if song.releaseYear != nil {
                return DJVoiceLanguageTemplates.formatted(templates.songLineAlbumYear, values)
            }
            return DJVoiceLanguageTemplates.formatted(templates.songLineAlbum, values)
        }
        if song.releaseYear != nil {
            return DJVoiceLanguageTemplates.formatted(templates.songLineYear, values)
        }
        return DJVoiceLanguageTemplates.formatted(templates.songLineBase, values)
    }

    /// Localized elapsed duration from raw dates, using the same day
    /// buckets as `DJEngine.elapsedText` but the table's unit words.
    private static func localizedElapsedText(since date: Date, now: Date, templates: DJVoiceLanguageTemplates) -> String {
        let days = max(0, Int(now.timeIntervalSince(date) / 86_400))
        return templates.elapsedText(days: days)
    }

    /// Memory facts about this song, localized: liked state, completion
    /// count, play count, and last-played duration from the raw dates.
    /// Returns nothing when the listener has no history with the song.
    private static func localizedMemorySentence(
        _ pick: DJPick, memory: MusicMemorySnapshot, now: Date, templates: DJVoiceLanguageTemplates
    ) -> String? {
        guard let track = memory.tracks[pick.song.videoId], track.plays > 0 else { return nil }
        if track.isLiked {
            return templates.memoryLiked
        }
        if track.completions >= 3 {
            return DJVoiceLanguageTemplates.formatted(templates.memoryCompletions, ["count": "\(track.completions)"])
        }
        if track.plays == 1 {
            let elapsed = localizedElapsedText(since: track.lastPlayedAt, now: now, templates: templates)
            return DJVoiceLanguageTemplates.formatted(templates.memoryLastPlayed, ["elapsed": elapsed])
        }
        return DJVoiceLanguageTemplates.formatted(templates.memoryPlays, ["count": "\(track.plays)"])
    }

    private static func localizedSessionIntroSentences(
        profile: DJVoiceProfile, memory: MusicMemorySnapshot, mode: DJListeningMode, hour: Int,
        templates: DJVoiceLanguageTemplates
    ) -> [String] {
        var sentences: [String] = []
        let greeting = templates.greeting(forHour: hour)
        switch profile.personality {
        case .energetic, .enthusiastic:
            sentences.append(DJVoiceLanguageTemplates.formatted(templates.sessionIntroEnergetic, ["greeting": greeting]))
        case .relaxed, .lateNight:
            sentences.append(DJVoiceLanguageTemplates.formatted(templates.sessionIntroRelaxed, ["greeting": greeting]))
        case .radioHost:
            sentences.append(DJVoiceLanguageTemplates.formatted(templates.sessionIntroRadio, ["greeting": greeting]))
        case .minimal:
            break
        case .humorous:
            sentences.append(DJVoiceLanguageTemplates.formatted(templates.sessionIntroHumorous, ["greeting": greeting]))
        default:
            sentences.append(DJVoiceLanguageTemplates.formatted(templates.sessionIntroDefault, ["greeting": greeting]))
        }
        sentences.append(DJVoiceLanguageTemplates.formatted(
            templates.sessionMode, ["mode": templates.modeTitle(for: mode)]))
        let artists = memory.topArtists(limit: 2)
        if artists.count == 2 {
            sentences.append(DJVoiceLanguageTemplates.formatted(
                templates.sessionArtistsTwo, ["artist1": artists[0], "artist2": artists[1]]))
        } else if artists.count == 1 {
            sentences.append(DJVoiceLanguageTemplates.formatted(
                templates.sessionArtistsOne, ["artist1": artists[0]]))
        }
        return sentences
    }

    private static func localizedSongIntroSentences(
        pick: DJPick, profile: DJVoiceProfile, memory: MusicMemorySnapshot, now: Date,
        templates: DJVoiceLanguageTemplates
    ) -> [String] {
        let song = localizedSongLine(pick.song, templates: templates)
        var sentences: [String] = []
        let lead: String
        switch profile.personality {
        case .energetic, .enthusiastic:
            lead = DJVoiceLanguageTemplates.formatted(templates.songIntroEnergetic, ["song": song])
        case .relaxed, .lateNight:
            lead = DJVoiceLanguageTemplates.formatted(templates.songIntroRelaxed, ["song": song])
        case .radioHost:
            lead = DJVoiceLanguageTemplates.formatted(templates.songIntroRadio, ["song": song])
        case .minimal:
            lead = DJVoiceLanguageTemplates.formatted(templates.songIntroMinimal, ["song": song])
        case .humorous:
            lead = DJVoiceLanguageTemplates.formatted(templates.songIntroHumorous, ["song": song])
        case .discovery:
            lead = pick.isNew
                ? DJVoiceLanguageTemplates.formatted(templates.songIntroDiscoveryNew, ["song": song])
                : DJVoiceLanguageTemplates.formatted(templates.songIntroDiscovery, ["song": song])
        default:
            lead = DJVoiceLanguageTemplates.formatted(templates.songIntroDefault, ["song": song])
        }
        sentences.append(lead)
        if let memory = localizedMemorySentence(pick, memory: memory, now: now, templates: templates) {
            sentences.append(memory)
        }
        return sentences
    }

    private static func localizedArtistDiscoverySentences(
        pick: DJPick, profile: DJVoiceProfile, templates: DJVoiceLanguageTemplates
    ) -> [String] {
        let song = localizedSongLine(pick.song, templates: templates)
        var sentences: [String] = []
        if pick.isNew {
            switch profile.personality {
            case .energetic, .enthusiastic:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.discoveryNewEnergetic, ["song": song]))
            case .discovery:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.discoveryNewDiscovery, ["song": song]))
            case .minimal:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.discoveryNewMinimal, ["song": song]))
            default:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.discoveryNewDefault, ["song": song]))
            }
        } else {
            sentences.append(DJVoiceLanguageTemplates.formatted(templates.discoveryKnown, ["song": song]))
        }
        return sentences
    }

    private static func localizedFavoriteSongSentences(
        pick: DJPick, profile: DJVoiceProfile, memory: MusicMemorySnapshot, now: Date,
        templates: DJVoiceLanguageTemplates
    ) -> [String] {
        let song = localizedSongLine(pick.song, templates: templates)
        var sentences: [String] = []
        let track = memory.tracks[pick.song.videoId]
        if let track, track.plays > 0 {
            let elapsed = localizedElapsedText(since: track.lastPlayedAt, now: now, templates: templates)
            switch profile.personality {
            case .energetic, .enthusiastic:
                sentences.append(DJVoiceLanguageTemplates.formatted(
                    templates.favoriteElapsedEnergetic, ["song": song, "elapsed": elapsed]))
            case .minimal:
                sentences.append(DJVoiceLanguageTemplates.formatted(
                    templates.favoriteElapsedMinimal, ["song": song, "elapsed": elapsed]))
            default:
                sentences.append(DJVoiceLanguageTemplates.formatted(
                    templates.favoriteElapsedDefault, ["song": song, "elapsed": elapsed]))
            }
        } else {
            sentences.append(DJVoiceLanguageTemplates.formatted(templates.favoriteNoHistory, ["song": song]))
        }
        if let memory = localizedMemorySentence(pick, memory: memory, now: now, templates: templates) {
            sentences.append(memory)
        }
        return sentences
    }

    private static func localizedLateNightSentences(
        pick: DJPick, profile: DJVoiceProfile, memory: MusicMemorySnapshot, now: Date, hour: Int,
        templates: DJVoiceLanguageTemplates
    ) -> [String] {
        // The time-of-day claim follows the actual hour, never the
        // context name: a late-night context during the day does not
        // pretend it is night.
        var sentences: [String] = []
        if isLateNight(hour: hour) {
            sentences.append(templates.lateNightLate)
        } else {
            sentences.append(DJVoiceLanguageTemplates.formatted(
                templates.lateNightDay, ["song": localizedSongLine(pick.song, templates: templates)]))
            return sentences
        }
        sentences.append(localizedSongLine(pick.song, templates: templates))
        if let memory = localizedMemorySentence(pick, memory: memory, now: now, templates: templates) {
            sentences.append(memory)
        }
        return sentences
    }

    private static func localizedTransitionSentences(
        pick: DJPick, profile: DJVoiceProfile, energetic: Bool, templates: DJVoiceLanguageTemplates
    ) -> [String] {
        let song = localizedSongLine(pick.song, templates: templates)
        var sentences: [String] = []
        if energetic {
            switch profile.personality {
            case .minimal:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.transitionEnergeticMinimal, ["song": song]))
            case .radioHost:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.transitionEnergeticRadio, ["song": song]))
            default:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.transitionEnergeticDefault, ["song": song]))
            }
        } else {
            switch profile.personality {
            case .minimal:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.transitionRelaxedMinimal, ["song": song]))
            case .radioHost:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.transitionRelaxedRadio, ["song": song]))
            default:
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.transitionRelaxedDefault, ["song": song]))
            }
        }
        return sentences
    }

    private static func localizedSongTransitionSentences(
        from: Song?, to: Song, profile: DJVoiceProfile, templates: DJVoiceLanguageTemplates
    ) -> [String] {
        var sentences: [String] = []
        if let from {
            sentences.append(DJVoiceLanguageTemplates.formatted(templates.songTransitionFromTo, [
                "fromSong": localizedSongLine(from, templates: templates),
                "toSong": localizedSongLine(to, templates: templates),
            ]))
            if let fromGenre = from.genre, let toGenre = to.genre,
               !fromGenre.isEmpty, !toGenre.isEmpty,
               MusicMemorySnapshot.key(fromGenre) != MusicMemorySnapshot.key(toGenre) {
                sentences.append(DJVoiceLanguageTemplates.formatted(templates.songTransitionGenre, [
                    "fromGenre": fromGenre, "toGenre": toGenre,
                ]))
            }
        } else {
            sentences.append(DJVoiceLanguageTemplates.formatted(
                templates.songTransitionNext, ["toSong": localizedSongLine(to, templates: templates)]))
        }
        return sentences
    }

    private static func localizedSessionSummarySentences(
        profile: DJVoiceProfile, memory: MusicMemorySnapshot, mode: DJListeningMode,
        templates: DJVoiceLanguageTemplates
    ) -> [String] {
        var sentences: [String] = [DJVoiceLanguageTemplates.formatted(
            templates.summaryWrap, ["mode": templates.modeTitle(for: mode)])]
        let artists = memory.topArtists(limit: 2)
        if artists.count == 2 {
            sentences.append(DJVoiceLanguageTemplates.formatted(
                templates.sessionArtistsTwo, ["artist1": artists[0], "artist2": artists[1]]))
        } else if artists.count == 1 {
            sentences.append(DJVoiceLanguageTemplates.formatted(
                templates.sessionArtistsOne, ["artist1": artists[0]]))
        }
        if memory.totalPlays > 0 {
            sentences.append(DJVoiceLanguageTemplates.formatted(
                templates.summaryPlays, ["count": "\(memory.totalPlays)"]))
        }
        switch profile.personality {
        case .minimal:
            break
        case .radioHost:
            sentences.append(templates.summaryThanksRadio)
        default:
            sentences.append(templates.summaryThanks)
        }
        return sentences
    }

    private static func ensurePeriod(_ sentence: String, language: String) -> String {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if trimmed.hasSuffix(".") || trimmed.hasSuffix("!") || trimmed.hasSuffix("?")
            || trimmed.hasSuffix("。") || trimmed.hasSuffix("！") || trimmed.hasSuffix("？") {
            return trimmed
        }
        let terminator = DJVoiceLocalizedTemplates.templates(for: language)?.terminator ?? "."
        return trimmed + terminator
    }
}
