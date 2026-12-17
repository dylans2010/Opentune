import Foundation

/// Per-song semantic/attribute analysis used by ranking and sequencing.
/// Everything here is derived from real metadata only — BPM, key and loudness
/// are represented as unknown (nil) when the catalogue doesn't provide them,
/// and confidence is tracked so ranking can discount guesses.
public struct MIESongProfile: Hashable, Sendable {
    /// Estimated energy 0...1 from genre/mood/era metadata.
    public var energy: Double
    /// Estimated valence 0...1 (sad↔happy).
    public var valence: Double
    /// Estimated tempo class 0...1 (slow↔fast) — a proxy, not measured BPM.
    public var tempo: Double
    /// How much the profile is evidence vs. guess.
    public var confidence: Double
    /// Canonical mood tags the song plausibly carries.
    public var moodTags: Set<String>
    /// Canonical genre tags.
    public var genreTags: Set<String>
    /// Whether the track appears instrumental.
    public var instrumental: Bool

    public init(
        energy: Double = 0.5,
        valence: Double = 0.5,
        tempo: Double = 0.5,
        confidence: Double = 0.3,
        moodTags: Set<String> = [],
        genreTags: Set<String> = [],
        instrumental: Bool = false
    ) {
        self.energy = energy
        self.valence = valence
        self.tempo = tempo
        self.confidence = confidence
        self.moodTags = moodTags
        self.genreTags = genreTags
        self.instrumental = instrumental
    }
}

/// Analyses songs semantically from metadata. No fabricated audio features:
/// energy/valence/tempo are heuristic estimates with explicit confidence.
public enum MIESemanticAnalyzer {
    /// Genre → (energy, tempo, valence) priors. Conservative mid-values where
    /// a genre is genuinely diverse.
    private static let genrePriors: [String: (energy: Double, tempo: Double, valence: Double)] = [
        "pop": (0.6, 0.55, 0.65),
        "hip-hop": (0.65, 0.6, 0.55),
        "r&b": (0.45, 0.4, 0.6),
        "rock": (0.7, 0.65, 0.5),
        "indie": (0.5, 0.5, 0.55),
        "alternative": (0.55, 0.55, 0.5),
        "electronic": (0.7, 0.7, 0.6),
        "dance": (0.8, 0.75, 0.7),
        "latin": (0.7, 0.7, 0.75),
        "k-pop": (0.65, 0.65, 0.7),
        "country": (0.5, 0.5, 0.65),
        "jazz": (0.4, 0.35, 0.6),
        "classical": (0.25, 0.3, 0.55),
        "metal": (0.85, 0.8, 0.4),
        "punk": (0.8, 0.75, 0.55),
        "folk": (0.4, 0.4, 0.6),
        "funk": (0.65, 0.6, 0.7),
        "afrobeats": (0.7, 0.7, 0.75),
        "lo-fi": (0.25, 0.25, 0.6),
        "blues": (0.4, 0.35, 0.45),
        "reggae": (0.55, 0.5, 0.7),
        "soundtrack": (0.5, 0.5, 0.6),
        "synthwave": (0.65, 0.6, 0.55),
        "gospel": (0.6, 0.55, 0.8),
        "j-pop": (0.6, 0.6, 0.7),
        "world": (0.55, 0.55, 0.65),
    ]

    /// Title/artist keyword → mood adjustments.
    private static let moodWordSignals: [(word: String, mood: String, strength: Double)] = [
        ("acoustic", "chill", 0.4), ("instrumental", "chill", 0.2), ("live", "energetic", 0.3),
        ("remix", "energetic", 0.25), ("slowed", "chill", 0.4), ("sped up", "energetic", 0.3),
        ("interlude", "chill", 0.3), ("skit", "chill", 0.2), ("demo", "chill", 0.1),
        ("acoustic version", "chill", 0.35), ("unplugged", "chill", 0.35),
        ("orchestral", "peaceful", 0.2), ("symphonic", "epic", 0.2),
    ]

    /// Computes the semantic profile for one song.
    public static func profile(for song: Song, intent: MIEGenerationIntent? = nil) -> MIESongProfile {
        var energy = 0.5
        var valence = 0.5
        var tempo = 0.5
        var confidence = 0.2
        var moodTags = Set<String>()
        var genreTags = Set<String>()
        var instrumental = false

        // Genre prior (real metadata).
        if let genre = song.genre, !genre.isEmpty {
            let folded = genre.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            if let canonical = MIELexicon.genres.first(where: { $0.key == folded })?.value
                ?? MIELexicon.genres[folded] {
                genreTags.insert(canonical)
                if let prior = genrePriors[canonical] {
                    energy = prior.energy
                    tempo = prior.tempo
                    valence = prior.valence
                    confidence = 0.55
                }
            } else {
                genreTags.insert(folded)
                confidence = 0.35
            }
        }

        // Title/artist keyword mood signals.
        let haystack = "\(song.title) \(song.artist) \(song.albumName ?? "")".lowercased()
        for (word, mood, strength) in moodWordSignals where haystack.contains(word) {
            moodTags.insert(mood)
            switch mood {
            case "chill": energy -= strength * 0.4; tempo -= strength * 0.3
            case "energetic": energy += strength * 0.4; tempo += strength * 0.3
            case "peaceful": valence += strength * 0.2
            default: break
            }
            confidence = max(confidence, 0.45)
        }

        // Explicit content nudges energy up slightly (proxy only).
        if song.isExplicit == true {
            energy += 0.05
        }

        // Era feel: very old recordings trend slower/acoustic; very new trend
        // brighter. Weak signal, low confidence contribution.
        if let year = song.releaseYear {
            confidence += 0.05
            if year < 1970 { tempo -= 0.05; energy -= 0.05 }
            if year > 2015 { valence += 0.05 }
        }
        if song.albumName != nil || song.releaseYear != nil {
            confidence += 0.05
        }

        if haystack.contains("instrumental") { instrumental = true }

        // Intent-aware mood tagging: if the request asks for moods, tag songs
        // whose metadata lexicon overlaps.
        if let intent {
            for mood in intent.moods {
                if songMatchesMood(song, mood: mood) { moodTags.insert(mood) }
            }
            for genre in intent.genres {
                if songMatchesGenre(song, genre: genre) { genreTags.insert(genre) }
            }
        }

        return MIESongProfile(
            energy: min(1, max(0, energy)),
            valence: min(1, max(0, valence)),
            tempo: min(1, max(0, tempo)),
            confidence: min(1, confidence),
            moodTags: moodTags,
            genreTags: genreTags,
            instrumental: instrumental
        )
    }

    /// Whether a song's metadata plausibly matches a canonical mood.
    public static func songMatchesMood(_ song: Song, mood: String) -> Bool {
        let haystack = "\(song.title) \(song.artist) \(song.albumName ?? "") \(song.genre ?? "")".lowercased()
        switch mood {
        case "chill": return ["chill", "relax", "mellow", "lofi", "lo-fi", "acoustic", "ambient", "soft", "smooth", "late night"].contains { haystack.contains($0) }
        case "energetic", "intense": return ["workout", "hype", "energetic", "intense", "hard", "heavy", "edm", "dance", "phonk", "drill", "trap"].contains { haystack.contains($0) }
        case "sad", "emotional": return ["sad", "emotional", "heartbreak", "tears", "cry", "melancholy", "ballad"].contains { haystack.contains($0) }
        case "happy", "uplifting": return ["happy", "upbeat", "summer", "sunshine", "feel good", "anthem", "joy"].contains { haystack.contains($0) }
        case "romantic": return ["love", "romantic", "valentine", "forever", "kiss", "heart"].contains { haystack.contains($0) }
        case "dark": return ["dark", "noir", "night", "midnight", "occult", "horror", "goth"].contains { haystack.contains($0) }
        case "dreamy", "peaceful": return ["dream", "ambient", "ethereal", "space", "float", "serene", "peaceful"].contains { haystack.contains($0) }
        case "nostalgic": return ["throwback", "retro", "classic", "oldies", "90s", "80s", "nostalgia"].contains { haystack.contains($0) }
        case "focused": return ["focus", "study", "instrumental", "ambient", "classical", "piano", "lofi"].contains { haystack.contains($0) }
        case "party": return ["party", "club", "dance", "disco", "house", "techno", "rave"].contains { haystack.contains($0) }
        default: return false
        }
    }

    /// Whether a song's metadata plausibly matches a canonical genre.
    public static func songMatchesGenre(_ song: Song, genre: String) -> Bool {
        let songGenre = (song.genre ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        if let canonical = MIELexicon.genres.first(where: { $0.key == songGenre })?.value, canonical == genre { return true }
        if songGenre == genre { return true }
        let haystack = "\(song.title) \(song.artist)".lowercased()
        for (alias, canonicalGenre) in MIELexicon.genres where canonicalGenre == genre && alias.count > 3 {
            if haystack.contains(alias) || songGenre.contains(alias) { return true }
        }
        return false
    }
}
