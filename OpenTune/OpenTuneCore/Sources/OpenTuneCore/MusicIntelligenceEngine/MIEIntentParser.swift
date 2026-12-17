import Foundation

/// Result of deterministic parsing: the structured intent plus artist names
/// that still need canonical resolution against the catalogue.
public struct MIEParseResult: Sendable {
    public var intent: MIEGenerationIntent
    public var unresolvedArtistNames: [String]

    public init(intent: MIEGenerationIntent, unresolvedArtistNames: [String] = []) {
        self.intent = intent
        self.unresolvedArtistNames = unresolvedArtistNames
    }
}

/// Deterministic natural-language understanding for music requests. This is
/// the authoritative parser: it runs without any model, understands negation,
/// artist relationships, eras, counts, durations and listening-history
/// requirements, and its hard constraints are enforced programmatically no
/// matter what any AI layer concludes.
public enum MIEIntentParser {
    private static let numberWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15,
        "twenty": 20, "twenty five": 25, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90, "hundred": 100,
    ]

    private static let clauseBreaks = CharacterSet(charactersIn: ",;.")

    /// Parses a free-form prompt into a structured intent.
    /// - Parameters:
    ///   - prompt: the raw user text.
    ///   - knownArtists: artist names the listener already has (library, memory)
    ///     used to recognise artist mentions without a catalogue round-trip.
    ///   - referenceCurrentTrack: true when "this song" refers to what is playing.
    public static func parse(
        _ prompt: String,
        knownArtists: [String] = [],
        referenceCurrentTrack: Bool = false
    ) -> MIEParseResult {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return MIEParseResult(intent: MIEGenerationIntent(rawPrompt: prompt))
        }

        var working = trimmed
        let lower = folded(working)

        var intent = MIEGenerationIntent(rawPrompt: trimmed)
        intent.scope = scope(in: lower)
        intent.explicitPolicy = explicitPolicy(in: lower)
        intent.instrumentalOnly = lower.contains("instrumental") || lower.contains("no vocals") || lower.contains("wordless")
        intent.unplayedOnly = unplayedOnly(in: lower)
        intent.playedOnly = playedOnly(in: lower) && !intent.unplayedOnly
        intent.discoveryPreference = discoveryPreference(in: lower)
        intent.targetSongCount = songCount(in: lower)
        intent.targetDurationMs = durationMs(in: lower)
        applyYearBounds(to: &intent, lower: lower)
        intent.energyArc = energyArc(in: lower)
        intent.referenceCurrentTrack = referenceCurrentTrack || referencesCurrentTrack(in: lower)
        intent.requiredAlbum = requiredAlbum(in: working, lower: lower)

        // --- Exclusions first: they shrink the text the artist parser sees. ---
        let (remaining, excludedArtists, excludedTerms, excludedSongKeys) = extractExclusions(from: working, knownArtists: knownArtists)
        working = remaining
        intent.excludedArtistNames = excludedArtists
        intent.excludedSongKeys = excludedSongKeys
        intent.excludedTerms = excludedTerms

        // --- Similarity references ("songs like Drake", "similar to X"). ---
        let (strippedSimilarity, similarityRefs) = extractSimilarityReferences(from: working, knownArtists: knownArtists)
        working = strippedSimilarity
        intent.similarityReferences = similarityRefs

        // --- Artist requirements with modes. ---
        let artistParse = extractArtistRequirements(from: working, knownArtists: knownArtists)
        working = artistParse.remainingText
        intent.artistRequirements = artistParse.requirements
        var unresolved = artistParse.unresolvedCandidates

        // --- Lexical fields on what remains. ---
        applyLexicalFields(to: &intent, text: working)

        // Short prompts that are just a name become an artist requirement.
        if intent.artistRequirements.isEmpty, intent.similarityReferences.isEmpty,
           unresolved.isEmpty, looksLikeBareArtistRequest(working, lower: folded(working)) {
            let candidate = cleanedArtistCandidate(working)
            if !candidate.isEmpty {
                unresolved.append(candidate)
            }
        }

        // Deduplicate unresolved candidates, preserving order, cap at 4.
        var seenUnresolved = Set<String>()
        unresolved = unresolved.filter { seenUnresolved.insert(folded($0)).inserted }.prefix(4).map { $0 }

        return MIEParseResult(intent: intent, unresolvedArtistNames: unresolved)
    }

    // MARK: - Scope / policy

    private static func scope(in lower: String) -> MIEMusicScope {
        let libraryMarkers = ["my library", "from my library", "in my library", "library only", "offline", "downloaded", "on my phone", "saved songs"]
        if libraryMarkers.contains(where: { lower.contains($0) }) { return .libraryOnly }
        let catalogMarkers = ["not in my library", "outside my library", "new music", "new songs", "new tracks", "music i don't have", "new to my library"]
        if catalogMarkers.contains(where: { lower.contains($0) }) { return .catalogOnly }
        return .catalogAndLibrary
    }

    private static func explicitPolicy(in lower: String) -> MIEExplicitPolicy {
        if lower.contains("clean") || lower.contains("no explicit") || lower.contains("explicit-free")
            || lower.contains("family friendly") || lower.contains("work friendly") || lower.contains("radio edit") {
            return .cleanOnly
        }
        if lower.contains("explicit") { return .allowed }
        return .unspecified
    }

    private static func unplayedOnly(in lower: String) -> Bool {
        let markers = [
            "haven't listened", "havent listened", "haven't heard", "havent heard",
            "never played", "never heard", "unplayed", "new to me", "don't know",
            "havent played", "have not listened", "have not heard", "don't recognize",
            "don't recognise", "unfamiliar", "first time hearing",
        ]
        return markers.contains { lower.contains($0) }
    }

    private static func playedOnly(in lower: String) -> Bool {
        let markers = ["already heard", "i've heard", "ive heard", "i have heard", "songs i've played", "stuff i've heard"]
        return markers.contains { lower.contains($0) }
    }

    private static func discoveryPreference(in lower: String) -> MIEDiscoveryPreference {
        if ["trending", "popular", "hits", "chart", "top 40", "viral", "mainstream"].contains(where: { lower.contains($0) }) {
            return .trending
        }
        if ["deep cuts", "deep cut", "obscure", "underground", "hidden gems", "forgotten", "deep cuts", "deep catalog", "deep catalogue"].contains(where: { lower.contains($0) }) {
            return .deepCuts
        }
        if ["new for me", "discover", "discovery", "something new", "new music", "fresh", "unheard", "brand new"].contains(where: { lower.contains($0) }) {
            return .newDiscovery
        }
        if ["favorite", "favourite", "i love", "i'm into", "im into", "my taste", "stuff i like", "on repeat", "i'm a fan", "im a fan", "i'm really into"].contains(where: { lower.contains($0) }) {
            return .favorites
        }
        return .balanced
    }

    private static func songCount(in lower: String) -> Int? {
        if let match = firstMatch(#"(\d{1,3})\s*(?:songs?|tracks?)\b"#, in: lower, group: 1),
           let value = Int(match), value >= 1, value <= 500 { return value }
        // "50 Drake songs" / "5 Taylor Swift songs": a short middle phrase
        // (artist name, mood, genre) between the count and the noun.
        if let countMatch = firstMatch(#"(\d{1,3})\s+[a-z][a-z '&.\-]{0,38}?\s+(?:songs?|tracks?)\b"#, in: lower, group: 1),
           let middle = firstMatch(#"(\d{1,3})\s+([a-z][a-z '&.\-]{0,38}?)\s+(?:songs?|tracks?)\b"#, in: lower, group: 2),
           let value = Int(countMatch), (1...500).contains(value),
           !middle.contains("hour") && !middle.contains("hr ") && !middle.contains("minute") && !middle.contains("min ") {
            return value
        }
        for (word, value) in numberWords.sorted(by: { $0.key.count > $1.key.count })
        where lower.contains("\(word) songs") || lower.contains("\(word) tracks") {
            if value >= 1, value <= 500 { return value }
        }
        return nil
    }

    private static func durationMs(in lower: String) -> Int64? {
        if let match = firstMatch(#"(\d{1,3})\s*(?:minutes?|mins?)\b"#, in: lower, group: 1), let m = Int(match), m >= 1 {
            return Int64(m) * 60_000
        }
        if let match = firstMatch(#"(\d{1,2})\s*(?:hours?|hrs?)\b"#, in: lower, group: 1), let h = Int(match), h >= 1 {
            return Int64(h) * 3_600_000
        }
        for (word, value) in numberWords {
            if lower.contains("\(word) minutes") { return Int64(value) * 60_000 }
            if lower.contains("\(word) hours") { return Int64(value) * 3_600_000 }
        }
        return nil
    }

    private static func applyYearBounds(to intent: inout MIEGenerationIntent, lower: String) {
        // Decades: "90s", "1990s", "80's", "2010s"
        if let match = firstMatch(#"\b(19|20)(\d)0s\b"#, in: lower, group: 0),
           let start = Int(match.filter(\.isNumber)), (1900...2029).contains(start) {
            intent.minYear = start
            intent.maxYear = start + 9
        }
        if intent.minYear == nil, let match = firstMatch(#"\b(\d)0s\b"#, in: lower, group: 1),
           let decade = Int(match), (5...9).contains(decade) {
            intent.minYear = 1900 + decade * 10
            intent.maxYear = intent.minYear! + 9
        }

        if intent.minYear == nil || intent.maxYear == nil {
            if let y = firstMatch(#"(?:before|prior to|older than|pre-)\s*(19|20)\d{2}"#, in: lower, group: 0),
               let year = Int(y.filter(\.isNumber)) {
                if intent.maxYear == nil { intent.maxYear = year - 1 }
            }
            if let y = firstMatch(#"(?:after|since|post-|newer than)\s*(19|20)\d{2}"#, in: lower, group: 0),
               let year = Int(y.filter(\.isNumber)) {
                if intent.minYear == nil { intent.minYear = year }
            }
        }
        if intent.minYear == nil, intent.maxYear == nil,
           let match = firstMatch(#"\b(?:from|in)\s+(19|20)\d{2}\b(?:\s+(?:to|until|through|til)\s+(19|20)\d{2})?"#, in: lower, group: 0) {
            let years = match.components(separatedBy: .whitespaces).compactMap { Int($0.filter(\.isNumber)) }.filter { (1900...2100).contains($0) }
            if years.count >= 2 {
                intent.minYear = min(years[0], years[1])
                intent.maxYear = max(years[0], years[1])
            } else if let year = years.first {
                intent.minYear = year
                intent.maxYear = year
            }
        }
        // Bare year: "2024 songs", "hits from 2019". Only when no other bound
        // was found, so range/decade/relative clauses keep precedence.
        if intent.minYear == nil, intent.maxYear == nil,
           let match = firstMatch(#"\b(19|20)\d{2}\b"#, in: lower, group: 0),
           let year = Int(match), (1950...2100).contains(year) {
            intent.minYear = year
            intent.maxYear = year
        }
    }

    private static func energyArc(in lower: String) -> MIEEnergyArc? {
        let arcCues = ["start", "begin", "build", "gradually", "progression", "arc", "into", "from", "to", "wind down", "wind-down", "escalate", "ramp"]
        guard arcCues.contains(where: { lower.contains($0) }) else { return nil }
        // Energy-ordered words; first occurrence sets start, last sets end.
        let orderedWords: [(word: String, energy: Double)] = [
            ("calm", 0.1), ("chill", 0.15), ("mellow", 0.2), ("soft", 0.2), ("acoustic", 0.15), ("quiet", 0.1),
            ("gentle", 0.15), ("relaxing", 0.15), ("peaceful", 0.1), ("soothing", 0.15), ("lo-fi", 0.15), ("lofi", 0.15),
            ("smooth", 0.3), ("dreamy", 0.3), ("atmospheric", 0.3), ("mid-tempo", 0.45), ("groovy", 0.5), ("funky", 0.5),
            ("upbeat", 0.6), ("energetic", 0.75), ("hype", 0.8), ("intense", 0.85), ("aggressive", 0.9),
            ("heavy", 0.85), ("hard", 0.8), ("workout", 0.9), ("epic", 0.85), ("anthemic", 0.7), ("driving", 0.7),
        ]
        var hits: [(position: Int, energy: Double)] = []
        for (word, energy) in orderedWords {
            if let range = lower.range(of: word) {
                hits.append((lower.distance(from: lower.startIndex, to: range.lowerBound), energy))
            }
        }
        guard hits.count >= 2 else { return nil }
        hits.sort { $0.position < $1.position }
        let start = hits.first!.energy
        let end = hits.last!.energy
        guard abs(end - start) > 0.25 else { return nil }
        return MIEEnergyArc(start: start, end: end)
    }

    private static func requiredAlbum(in working: String, lower: String) -> String? {
        for marker in ["from the album ", "from album ", "album ", "the album \"", "the album '"] {
            guard let range = lower.range(of: marker) else { continue }
            var tail = substring(working, matching: lower, range: range.upperBound..<lower.endIndex)
            // Cut at clause boundary or trailing request words.
            for stop in [",", ";", ".", " and then", " then ", " with ", " featuring ", " feat ", " ft "] {
                if let cut = tail.range(of: stop) { tail = String(tail[..<cut.lowerBound]) }
            }
            tail = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            if tail.hasSuffix("\"") || tail.hasSuffix("'") { tail.removeLast() }
            let cleaned = tail.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !cleaned.isEmpty, cleaned.count <= 80, !MIELexicon.artistStopwords.contains(folded(cleaned)) {
                return cleaned
            }
        }
        return nil
    }

    private static func referencesCurrentTrack(in lower: String) -> Bool {
        let markers = ["this song", "the current song", "like this", "the second half", "this track", "what's playing", "currently playing", "the song that's playing"]
        return markers.contains { lower.contains($0) }
    }

    // MARK: - Exclusions

    /// Extracts "without X", "no X", "except X" style clauses. Returns the
    /// prompt with those clauses removed plus what they excluded.
    private static func extractExclusions(
        from text: String, knownArtists: [String]
    ) -> (remaining: String, artists: [String], terms: [String], songKeys: [String]) {
        let lower = folded(text)
        var excludedArtists: [String] = []
        var excludedTerms: [String] = []
        var excludedSongs: [String] = []
        var cuts: [Range<String.Index>] = []

        let markers = [
            "without", "except", "excluding", "exclude", "other than", "besides",
            "don't include", "do not include", "dont include", "never include",
            "no ", "not ", "remove", "minus", "skip",
        ]
        var searchStart = lower.startIndex
        while let markerRange = markers.lazy.compactMap({ lower.range(of: $0, range: searchStart..<lower.endIndex) }).first {
            // Require a word boundary before the marker so "cannot"/"casino"
            // don't register as exclusions.
            if markerRange.lowerBound > lower.startIndex,
               isWordChar(lower[lower.index(before: markerRange.lowerBound)]) {
                searchStart = markerRange.upperBound
                continue
            }
            // Determine where the excluded object ends: clause punctuation or
            // a strong contrast conjunction.
            let objectStart = markerRange.upperBound
            var objectEnd = lower.endIndex
            for boundary in [",", ";", ".", " but ", " however ", " instead ", " though "] {
                if let b = lower.range(of: boundary, range: objectStart..<lower.endIndex) {
                    objectEnd = min(objectEnd, b.lowerBound)
                }
            }
            let objectLower = String(lower[objectStart..<objectEnd])
            let objectOriginal = substring(text, matching: lower, range: objectStart..<objectEnd)
            let trimmedObject = objectOriginal.trimmingCharacters(in: .whitespacesAndNewlines)

            if !trimmedObject.isEmpty {
                // Artists inside the excluded object.
                var matchedArtist = false
                for artist in knownArtists where !artist.isEmpty {
                    if phraseOccurs(artist, in: objectLower) {
                        if !excludedArtists.contains(where: { folded($0) == folded(artist) }) {
                            excludedArtists.append(artist)
                        }
                        matchedArtist = true
                    }
                }
                if !matchedArtist {
                    // Look for capitalised artist-like names in the original object.
                    for name in capitalizedPhrases(in: objectOriginal) where !isStopwordPhrase(name) {
                        if !excludedArtists.contains(where: { folded($0) == folded(name) }) {
                            excludedArtists.append(name)
                        }
                    }
                }
                // Song exclusion: "the song X" / "X by Y" patterns keep whole object.
                if lower.contains("song") || lower.contains("track") {
                    excludedSongs.append(trimmedObject)
                } else if !matchedArtist {
                    // Remaining excluded words become excluded terms (genres,
                    // moods, explicit instructions like "explicit music").
                    let cleaned = objectLower
                        .replacingOccurrences(of: "music", with: "")
                        .replacingOccurrences(of: "songs", with: "")
                        .replacingOccurrences(of: "tracks", with: "")
                        .replacingOccurrences(of: "please", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty { excludedTerms.append(cleaned) }
                }
            }

            // Remove the whole marker+object span from the text.
            let cutStart = lower.index(markerRange.lowerBound, offsetBy: -leadingSpaceCount(before: markerRange.lowerBound, in: lower))
            cuts.append(cutStart..<objectEnd)
            searchStart = objectEnd
        }

        var remaining = removingSpans(from: text, spans: cuts, in: lower)
        // Collapse leftover separators.
        while remaining.contains("  ") { remaining = remaining.replacingOccurrences(of: "  ", with: " ") }
        remaining = remaining.replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: ", ,", with: ",")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if remaining.hasPrefix(",") { remaining.removeFirst() }
        if remaining.hasPrefix("and ") { remaining.removeFirst(4) }
        if remaining.hasPrefix("but ") { remaining.removeFirst(4) }
        return (remaining, excludedArtists, excludedTerms, excludedSongs)
    }

    // MARK: - Similarity

    /// Extracts "songs like X", "similar to X", "in the style of X", "artists
    /// like X", "X-esque" references. Those names seed similarity retrieval but
    /// are NOT participation constraints.
    private static func extractSimilarityReferences(from text: String, knownArtists: [String]) -> (remaining: String, refs: [String]) {
        let lower = folded(text)
        var refs: [String] = []
        var consumed: [Range<String.Index>] = []

        // Marker phrases; the reference is the artist-ish text right after.
        let markers = [
            "similar to", "songs like", "song like", "music like", "tracks like",
            "artists like", "artist like", "bands like", "band like", "stuff like",
            "something like", "sounds like", "vibes like", "in the style of",
            "inspired by", "in the vein of", "along the lines of", "reminds me of",
        ]
        for marker in markers {
            var search = lower.startIndex
            while let range = lower.range(of: marker, range: search..<lower.endIndex) {
                let tailStart = range.upperBound
                var tailEnd = lower.endIndex
                for boundary in [",", ";", ".", " but ", " however ", " and then ", " with ", " featuring "] {
                    if let b = lower.range(of: boundary, range: tailStart..<lower.endIndex) {
                        tailEnd = min(tailEnd, b.lowerBound)
                    }
                }
                let tail = String(lower[tailStart..<tailEnd])
                let originalTail = substring(text, matching: lower, range: tailStart..<tailEnd)
                let candidate = bestArtistName(in: originalTail, lowerTail: tail, knownArtists: knownArtists)
                if !candidate.isEmpty, !refs.contains(where: { folded($0) == folded(candidate) }) {
                    refs.append(candidate)
                }
                consumed.append(range.lowerBound..<tailEnd)
                search = tailEnd
            }
        }
        // "X-esque" / "X-like" suffix references: "Drake-like artists".
        for suffix in ["-like", "esque"] {
            var search = lower.startIndex
            while let range = lower.range(of: suffix, range: search..<lower.endIndex) {
                // Take up to 4 words before the suffix, back to clause boundary.
                let headEnd = range.lowerBound
                var headStart = lower.startIndex
                for boundary in [",", ";", ".", " but ", " however "] {
                    if let b = lower.range(of: boundary, range: lower.startIndex..<headEnd), b.upperBound > headStart {
                        headStart = b.upperBound
                    }
                }
                let headLower = String(lower[headStart..<headEnd])
                let headOriginal = substring(text, matching: lower, range: headStart..<headEnd)
                let words = headLower.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "&" && $0 != "-" && $0 != "." })
                let tailWords = words.suffix(4).map(String.init)
                let candidateLower = tailWords.joined(separator: " ")
                var candidate = ""
                for artist in knownArtists where !artist.isEmpty {
                    if phraseOccurs(artist, in: candidateLower) || candidateLower.contains(folded(artist)) {
                        candidate = artist
                        break
                    }
                }
                if candidate.isEmpty {
                    let phrases = capitalizedPhrases(in: headOriginal)
                    candidate = phrases.last ?? ""
                }
                if !candidate.isEmpty, !refs.contains(where: { folded($0) == folded(candidate) }) {
                    refs.append(candidate)
                }
                // Consume the suffix plus up to the last 4 words before it —
                // enough for "Drake"/"The Weeknd" without eating clause mood.
                var consumeStart = headStart
                var wordStarts: [String.Index] = [headStart]
                var i = headStart
                while i < headEnd {
                    if lower[i] == " " {
                        let next = lower.index(after: i)
                        if next < headEnd { wordStarts.append(next) }
                    }
                    i = lower.index(after: i)
                }
                if wordStarts.count > 4 {
                    consumeStart = wordStarts[wordStarts.count - 4]
                }
                consumed.append(consumeStart..<range.upperBound)
                search = range.upperBound
            }
        }

        // Bare "like X" where X is a known artist or capitalised name.
        // Requires a resolved candidate before consuming, so "feel like"
        // never strips text.
        var search = lower.startIndex
        while let range = lower.range(of: "like ", range: search..<lower.endIndex) {
            let precededByBoundary = range.lowerBound == lower.startIndex
                || !isWordChar(lower[lower.index(before: range.lowerBound)])
            guard precededByBoundary else { search = range.upperBound; continue }
            let tailStart = range.upperBound
            var tailEnd = lower.endIndex
            for boundary in [",", ";", ".", " but ", " however ", " and then "] {
                if let b = lower.range(of: boundary, range: tailStart..<lower.endIndex) {
                    tailEnd = min(tailEnd, b.lowerBound)
                }
            }
            let tail = String(lower[tailStart..<tailEnd])
            let originalTail = substring(text, matching: lower, range: tailStart..<tailEnd)
            let candidate = bestArtistName(in: originalTail, lowerTail: tail, knownArtists: knownArtists)
            if !candidate.isEmpty, !refs.contains(where: { folded($0) == folded(candidate) }) {
                refs.append(candidate)
                consumed.append(range.lowerBound..<tailEnd)
            }
            search = tailEnd
        }

        var remaining = removingSpans(from: text, spans: consumed, in: lower)
        while remaining.contains("  ") { remaining = remaining.replacingOccurrences(of: "  ", with: " ") }
        remaining = remaining.replacingOccurrences(of: " ,", with: ",")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (remaining, refs)
    }

    // MARK: - Artist requirements

    private struct ArtistParse {
        var requirements: [MIEArtistRequirement] = []
        var unresolvedCandidates: [String] = []
        var remainingText: String
    }

    private static func extractArtistRequirements(from text: String, knownArtists: [String]) -> ArtistParse {
        var result = ArtistParse(remainingText: text)
        let lower = folded(text)

        // 1. Known artists found in the prompt.
        var mentions: [(name: String, range: Range<String.Index>)] = []
        for artist in knownArtists where !artist.isEmpty {
            var search = lower.startIndex
            while let range = phraseRange(of: artist, in: lower, from: search) {
                mentions.append((artist, range))
                search = range.upperBound
            }
        }
        // Merge overlapping mentions (longest artist name wins).
        mentions.sort {
            lower.distance(from: $0.range.lowerBound, to: $0.range.upperBound)
                > lower.distance(from: $1.range.lowerBound, to: $1.range.upperBound)
        }
        var occupied: [Range<String.Index>] = []
        var uniqueMentions: [(name: String, range: Range<String.Index>)] = []
        for mention in mentions {
            if occupied.contains(where: { $0.overlaps(mention.range) }) { continue }
            occupied.append(mention.range)
            uniqueMentions.append(mention)
        }
        uniqueMentions.sort { $0.range.lowerBound < $1.range.lowerBound }

        // Capitalised phrases not covered by known artists → unresolved
        // candidates for catalogue resolution (bounded). Compound phrases are
        // split on collaboration connectors so "Drake & Future" yields both.
        let covered = occupied
        for phrase in capitalizedPhrases(in: text) where !isStopwordPhrase(phrase) {
            for part in splitArtistPhrase(phrase) {
                guard let phraseRange = phraseRange(of: part, in: lower) else { continue }
                if covered.contains(where: { $0.overlaps(phraseRange) }) { continue }
                if !result.unresolvedCandidates.contains(where: { folded($0) == folded(part) }) {
                    result.unresolvedCandidates.append(part)
                }
            }
        }

        guard !uniqueMentions.isEmpty || !result.unresolvedCandidates.isEmpty else {
            return result
        }

        // 2. Determine mode per mention from surrounding clause context.
        let noFeatures = lower.contains("no features") || lower.contains("no collabs") || lower.contains("no collaborations")
            || lower.contains("solo") || lower.contains("just ") || lower.contains("only ")
        let clauseText = { (range: Range<String.Index>) -> String in
            clauseAround(range, in: lower)
        }

        var groups: [[(name: String, range: Range<String.Index>)]] = []
        var currentGroup: [(name: String, range: Range<String.Index>)] = []
        for (index, mention) in uniqueMentions.enumerated() {
            let context = clauseText(mention.range)
            let isSimilarity = similarityContext(context)
            if isSimilarity {
                if !result.requirements.contains(where: { $0.mode == .similarToArtist && folded($0.name) == folded(mention.name) }) {
                    // Similarity mentions are handled as references upstream;
                    // if one slipped through, record it as a soft reference.
                    result.requirements.append(MIEArtistRequirement(name: mention.name, mode: .similarToArtist))
                }
                continue
            }
            _ = index
            if currentGroup.isEmpty {
                currentGroup.append(mention)
            } else {
                let prev = currentGroup.last!
                if sameClause(prev.range, mention.range, in: lower), joinedByAnd(prev.range, mention.range, in: lower) {
                    currentGroup.append(mention)
                } else {
                    groups.append(currentGroup)
                    currentGroup = [mention]
                }
            }
        }
        if !currentGroup.isEmpty { groups.append(currentGroup) }

        var groupID = 0
        for group in groups {
            defer { groupID += 1 }
            let names = group.map(\.name)
            let context = group.map { clauseText($0.range) }.joined(separator: " ")
            let contextLower = folded(context)

            // Featured-only: "songs where X is featured", "X featured", "feat. X"
            if contextLower.contains("featured") || contextLower.contains("as a feature") || contextLower.contains("feature") {
                if contextLower.contains("featuring") || contextLower.contains("feat") {
                    // Collaboration: first artist primary, partner featured.
                    if names.count >= 2 {
                        let primary = names[0]
                        let partners = Array(names.dropFirst())
                        for partner in partners {
                            result.requirements.append(MIEArtistRequirement(
                                name: primary, mode: .requiredArtist,
                                featuredPartner: partner, groupID: groupID
                            ))
                        }
                        continue
                    }
                }
                if names.count == 1 {
                    result.requirements.append(MIEArtistRequirement(name: names[0], mode: .featuredArtistOnly, groupID: groupID))
                    continue
                }
            }

            // Collaboration without the word "featured": "X feat. Y", "X ft Y", "X featuring Y"
            if names.count >= 2, contextLower.contains("feat") || contextLower.contains("ft.") || contextLower.contains("ft ") {
                for partner in names.dropFirst() {
                    result.requirements.append(MIEArtistRequirement(
                        name: names[0], mode: .requiredArtist,
                        featuredPartner: partner, groupID: groupID
                    ))
                }
                continue
            }

            // Similarity handled above; check "like X" inside clause.
            if similarityContext(contextLower) {
                result.requirements.append(MIEArtistRequirement(name: names[0], mode: .similarToArtist, groupID: groupID))
                continue
            }

            if names.count >= 2 {
                // "X and Y" — decide any-vs-all by "together"/"with both" cues.
                let together = contextLower.contains("together") || contextLower.contains("both")
                    || contextLower.contains("duet") || contextLower.contains("collab")
                if together {
                    for name in names {
                        result.requirements.append(MIEArtistRequirement(name: name, mode: .allRequestedArtists, groupID: groupID))
                    }
                } else {
                    for name in names {
                        result.requirements.append(MIEArtistRequirement(name: name, mode: .anyRequestedArtist, groupID: groupID))
                    }
                }
                continue
            }

            let name = names[0]
            // Solo / primary modes.
            if contextLower.contains("primary") || contextLower.contains("as the main") || contextLower.contains("main artist") {
                result.requirements.append(MIEArtistRequirement(name: name, mode: .primaryArtistOnly, groupID: groupID))
            } else if noFeatures || contextLower.contains("solo") || contextLower.contains("only ") && contextLower.contains(name.lowercased()) {
                result.requirements.append(MIEArtistRequirement(name: name, mode: .soloArtistOnly, groupID: groupID))
            } else if contextLower.contains("collaborator") || contextLower.contains("collabs") || contextLower.contains("features") && !contextLower.contains("featuring") {
                result.requirements.append(MIEArtistRequirement(name: name, mode: .collaboratorDiscovery, groupID: groupID))
            } else {
                result.requirements.append(MIEArtistRequirement(name: name, mode: .requiredArtist, groupID: groupID))
            }
        }

        // Unresolved candidates get a provisional requiredArtist requirement so
        // the catalogue resolver can confirm them; if resolution fails they are
        // dropped before validation (never guessed into results).
        for candidate in result.unresolvedCandidates {
            result.requirements.append(MIEArtistRequirement(name: candidate, mode: .requiredArtist, groupID: -1))
        }

        // Strip artist mention spans from the remaining text so lexical
        // extraction doesn't treat artist names as genres/moods.
        var spans = occupied
        // Also strip capitalized candidate phrases.
        for phrase in capitalizedPhrases(in: text) where !isStopwordPhrase(phrase) {
            if let r = phraseRange(of: phrase, in: lower), !spans.contains(where: { $0.overlaps(r) }) {
                spans.append(r)
            }
        }
        var remaining = removingSpans(from: text, spans: spans, in: lower)
        while remaining.contains("  ") { remaining = remaining.replacingOccurrences(of: "  ", with: " ") }
        result.remainingText = remaining.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }

    private static func similarityContext(_ clauseLower: String) -> Bool {
        let markers = [" like ", "similar to", "artists like", "music like", "songs like", "in the style of", "inspired by", "reminds me of", "sounds like", "vibes like", "-esque"]
        return markers.contains { clauseLower.contains($0) }
    }

    private static func sameClause(_ a: Range<String.Index>, _ b: Range<String.Index>, in lower: String) -> Bool {
        let start = min(a.lowerBound, b.lowerBound)
        let end = max(a.upperBound, b.upperBound)
        let between = String(lower[start..<end])
        return !between.contains(",") && !between.contains(".") && !between.contains(";")
    }

    private static func joinedByAnd(_ a: Range<String.Index>, _ b: Range<String.Index>, in lower: String) -> Bool {
        let (lo, hi) = a.lowerBound < b.lowerBound ? (a, b) : (b, a)
        let between = String(lower[lo.upperBound..<hi.lowerBound])
        return between.contains(" and ") || between.contains(" & ") || between.contains(" + ")
            || between.contains(" x ") || between.contains(" or ")
    }

    private static func clauseAround(_ range: Range<String.Index>, in lower: String) -> String {
        var start = range.lowerBound
        var end = range.upperBound
        for boundary in [",", ";", "."] {
            if let b = lower.range(of: boundary, range: lower.startIndex..<range.lowerBound), b.upperBound > start {
                start = b.upperBound
            }
        }
        // Prefer nearest preceding boundary.
        var bestStart = lower.startIndex
        for boundary in [",", ";", "."] {
            if let b = lower.range(of: boundary, range: lower.startIndex..<range.lowerBound), b.upperBound > bestStart {
                bestStart = b.upperBound
            }
        }
        start = bestStart
        var bestEnd = lower.endIndex
        for boundary in [",", ";", "."] {
            if let b = lower.range(of: boundary, range: range.upperBound..<lower.endIndex), b.lowerBound < bestEnd {
                bestEnd = b.lowerBound
            }
        }
        end = bestEnd
        return String(lower[start..<end])
    }

    // MARK: - Lexical fields

    private static func applyLexicalFields(to intent: inout MIEGenerationIntent, text: String) {
        let lower = folded(text)

        // Multi-word phrases first (longest alias wins).
        var consumedRanges: [Range<String.Index>] = []
        func consume(_ alias: String) {
            var search = lower.startIndex
            while let range = lower.range(of: alias, range: search..<lower.endIndex) {
                consumedRanges.append(range)
                search = range.upperBound
            }
        }

        let moodAliases = MIELexicon.moods.keys.sorted { $0.count > $1.count }
        for alias in moodAliases where alias.contains(" ") {
            if lower.contains(alias) {
                intent.moods.append(MIELexicon.moods[alias]!)
                consume(alias)
            }
        }
        let genreAliases = MIELexicon.genres.keys.sorted { $0.count > $1.count }
        for alias in genreAliases where alias.contains(" ") {
            if lower.contains(alias) {
                intent.genres.append(MIELexicon.genres[alias]!)
                consume(alias)
            }
        }
        let activityAliases = MIELexicon.activities.keys.sorted { $0.count > $1.count }
        for alias in activityAliases where alias.contains(" ") {
            if lower.contains(alias) {
                intent.activities.append(MIELexicon.activities[alias]!)
                consume(alias)
            }
        }
        let languageAliases = MIELexicon.languages.keys.sorted { $0.count > $1.count }
        for alias in languageAliases where alias.contains(" ") {
            if lower.contains(alias) {
                intent.languages.append(MIELexicon.languages[alias]!)
                consume(alias)
            }
        }

        // Single-word aliases: scan remaining text word by word. Aliases can
        // overlap ("late night" + "night drive"), so removal goes through the
        // span-merging helper — raw removeSubrange would invalidate indices.
        let remaining = removingSpans(from: lower, spans: consumedRanges, in: lower)
        let words = remaining.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        for word in words {
            if let mood = MIELexicon.moods[word] { intent.moods.append(mood) }
            if let genre = MIELexicon.genres[word] { intent.genres.append(genre) }
            if let activity = MIELexicon.activities[word] { intent.activities.append(activity) }
            if let language = MIELexicon.languages[word] { intent.languages.append(language) }
        }

        // Deduplicate preserving order.
        func dedupe(_ list: [String]) -> [String] {
            var seen = Set<String>()
            return list.filter { seen.insert($0).inserted }
        }
        intent.moods = dedupe(intent.moods)
        intent.genres = dedupe(intent.genres)
        intent.activities = dedupe(intent.activities)
        intent.languages = dedupe(intent.languages)

        // Descriptors: leftover meaningful words (bounded) for the semantic pass.
        var stopset = MIELexicon.artistStopwords
        for alias in MIELexicon.moods.keys { stopset.insert(alias) }
        for alias in MIELexicon.genres.keys { stopset.insert(alias) }
        for alias in MIELexicon.activities.keys { stopset.insert(alias) }
        for alias in MIELexicon.languages.keys { stopset.insert(alias) }
        var descriptors: [String] = []
        for word in words where word.count > 2 && !stopset.contains(word) && !descriptors.contains(word) {
            descriptors.append(word)
            if descriptors.count >= 12 { break }
        }
        intent.descriptors = descriptors
    }

    // MARK: - Small helpers

    private static func folded(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
    }

    private static func substring(_ original: String, matching foldedOriginal: String, range: Range<String.Index>) -> String {
        let distance = foldedOriginal.distance(from: foldedOriginal.startIndex, to: range.lowerBound)
        let length = foldedOriginal.distance(from: range.lowerBound, to: range.upperBound)
        guard distance >= 0, length >= 0 else { return "" }
        let start = original.index(original.startIndex, offsetBy: min(distance, original.count))
        let end = original.index(start, offsetBy: min(length, original.distance(from: start, to: original.endIndex)))
        let slice = String(original[start..<end])
        // Folding can change lengths for a few scalars; if the slice doesn't
        // round-trip, fall back to the folded text (names are matched
        // normalised anyway).
        if folded(slice) == String(foldedOriginal[range]) { return slice }
        return String(foldedOriginal[range])
    }

    /// Removes `spans` (ranges inside `folded`) from `original`. String.Index
    /// values are only valid within the string that produced them, so spans
    /// found in the folded copy are mapped back by character distance and
    /// clamped — folding can change lengths for a few scalars.
    private static func removingSpans(from original: String, spans: [Range<String.Index>], in folded: String) -> String {
        var cuts: [(Int, Int)] = []
        for span in spans {
            let start = folded.distance(from: folded.startIndex, to: span.lowerBound)
            let end = folded.distance(from: folded.startIndex, to: span.upperBound)
            cuts.append((min(start, original.count), min(end, original.count)))
        }
        cuts.sort { $0.0 < $1.0 }
        var merged: [(Int, Int)] = []
        for cut in cuts where cut.1 > cut.0 {
            if var last = merged.last, cut.0 <= last.1 {
                last.1 = max(last.1, cut.1)
                merged[merged.count - 1] = last
            } else {
                merged.append(cut)
            }
        }
        var result = ""
        var cursor = original.startIndex
        for (start, end) in merged {
            let s = original.index(original.startIndex, offsetBy: start)
            let e = original.index(original.startIndex, offsetBy: end)
            result += original[cursor..<s]
            cursor = e
        }
        result += original[cursor...]
        return result
    }

    private static func firstMatch(_ pattern: String, in text: String, group: Int) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > group else { return nil }
        return ns.substring(with: match.range(at: group))
    }

    private static func phraseOccurs(_ phrase: String, in lower: String) -> Bool {
        phraseRange(of: phrase, in: lower) != nil
    }

    /// Finds `phrase` inside `lower` on word boundaries, returning its range.
    private static func phraseRange(of phrase: String, in lower: String, from start: String.Index? = nil) -> Range<String.Index>? {
        let needle = folded(phrase)
        guard !needle.isEmpty else { return nil }
        var searchStart = start ?? lower.startIndex
        while let range = lower.range(of: needle, range: searchStart..<lower.endIndex) {
            let beforeOK = range.lowerBound == lower.startIndex || !isWordChar(lower[lower.index(before: range.lowerBound)])
            let afterIndex = range.upperBound
            let afterOK = afterIndex == lower.endIndex || !isWordChar(lower[afterIndex])
            if beforeOK && afterOK { return range }
            searchStart = range.upperBound
        }
        return nil
    }

    private static func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    private static func leadingSpaceCount(before index: String.Index, in lower: String) -> Int {
        var count = 0
        var i = index
        while i > lower.startIndex {
            let prev = lower.index(before: i)
            if lower[prev] == " " { count += 1; i = prev } else { break }
        }
        return count
    }

    /// Capitalised phrases in the original-cased text (1–4 words).
    private static func capitalizedPhrases(in text: String) -> [String] {
        var phrases: [String] = []
        let words = text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "." || $0 == "!" || $0 == "?" }).map { $0.trimmingCharacters(in: .whitespaces) }
        for segment in words {
            let tokens = segment.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            var current: [String] = []
            func flush() {
                guard !current.isEmpty else { return }
                let phrase = current.joined(separator: " ")
                if current.count <= 4, phrase.count <= 40 { phrases.append(phrase) }
                current.removeAll()
            }
            for token in tokens {
                let trimmed = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"'()[]{}"))
                let isCapitalized = trimmed.first.map { $0.isUppercase } ?? false
                let allowedConnector = ["&", "and", "feat.", "ft.", "featuring", "x", "vs", "with"].contains(trimmed.lowercased())
                if isCapitalized || allowedConnector {
                    current.append(trimmed)
                } else {
                    flush()
                }
            }
            flush()
        }
        return phrases
    }

    /// Splits "A & B" / "A and B" / "A feat. B" style phrases into parts.
    /// Slashes are kept ("AC/DC" is one artist).
    private static func splitArtistPhrase(_ phrase: String) -> [String] {
        var parts: [String] = []
        var current = ""
        let lower = folded(phrase)
        var index = phrase.startIndex
        while index < phrase.endIndex {
            let ch = phrase[index]
            let rest = String(phrase[index...]).lowercased()
            var matched = false
            for separator in [" featuring ", " feat. ", " ft. ", " and ", " & ", " x ", " + "] {
                if rest.hasPrefix(separator) {
                    let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { parts.append(trimmed) }
                    current = ""
                    index = phrase.index(index, offsetBy: separator.count)
                    matched = true
                    break
                }
            }
            if matched { continue }
            _ = lower
            current.append(ch)
            index = phrase.index(after: index)
        }
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append(trimmed) }
        return parts.isEmpty ? [phrase] : parts
    }

    private static func isStopwordPhrase(_ phrase: String) -> Bool {
        let words = phrase.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard !words.isEmpty else { return true }
        return words.allSatisfy { MIELexicon.artistStopwords.contains($0) || $0.count <= 1 }
    }

    private static func cleanedArtistCandidate(_ text: String) -> String {
        var candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["songs by ", "music by ", "tracks by ", "by ", "artist ", "make me ", "give me ", "i want ", "play ", "some "] {
            if candidate.lowercased().hasPrefix(prefix) {
                candidate = String(candidate.dropFirst(prefix.count))
            }
        }
        for suffix in [" songs", " music", " tracks", " playlist", " mix"] {
            if candidate.lowercased().hasSuffix(suffix) {
                candidate = String(candidate.dropLast(suffix.count))
            }
        }
        return candidate.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func looksLikeBareArtistRequest(_ working: String, lower: String) -> Bool {
        let words = lower.split(whereSeparator: { $0.isWhitespace }).count
        guard words <= 5, words >= 1 else { return false }
        // Must not contain obvious non-artist request structure.
        let nonArtistSignals = ["mood", "vibe", "genre", "happy", "sad", "chill", "energetic", "party", "workout", "sleep", "focus", "love", "like", "similar", "mix", "playlist for", "music for"]
        if nonArtistSignals.contains(where: { lower.contains($0) }) { return false }
        return true
    }

    private static func bestArtistName(in tailOriginal: String, lowerTail: String, knownArtists: [String]) -> String {
        // Prefer a known artist occurring in the tail.
        var best: String = ""
        var bestLength = 0
        for artist in knownArtists {
            if let range = phraseRange(of: artist, in: lowerTail), !artist.isEmpty {
                let length = folded(artist).count
                if length > bestLength { best = artist; bestLength = length }
                _ = range
            }
        }
        if !best.isEmpty { return best }
        // Otherwise take the leading capitalised run.
        let phrases = capitalizedPhrases(in: tailOriginal)
        return phrases.first ?? ""
    }
}
