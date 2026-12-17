import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// AI-assisted interpretation layer. The model may enrich the deterministic
/// parse (misspellings, multilingual phrasing, implied moods) but it is never
/// authoritative: every hard constraint it suggests is re-validated
/// deterministically, and its output is ignored entirely when the model is
/// unavailable, offline, or returns garbage.
public enum MIEPromptInterpreter {
    /// Interprets a prompt. Always starts from the deterministic parse; the
    /// model can only add moods/genres/descriptors/artist candidates and a
    /// playlist title — never remove hard constraints.
    public static func interpret(
        _ prompt: String,
        base: MIEParseResult,
        knownArtists: [String] = [],
        allowModel: Bool = true
    ) async -> MIEInterpretation {
        var interpretation = MIEInterpretation(intent: base.intent, unresolvedArtistNames: base.unresolvedArtistNames)
        #if canImport(FoundationModels)
        if allowModel, #available(iOS 26.0, macOS 26.0, *) {
            interpretation.usedModel = await enrichWithModel(prompt, interpretation: &interpretation, knownArtists: knownArtists)
        }
        #endif
        return interpretation
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    private static func enrichWithModel(
        _ prompt: String,
        interpretation: inout MIEInterpretation,
        knownArtists: [String]
    ) async -> Bool {
        guard case .available = SystemLanguageModel.default.availability else { return false }
        let artistHints = knownArtists.prefix(40).joined(separator: ", ")
        let instructions = """
        You interpret music playlist requests. Reply with ONLY these labelled lines, nothing else:
        TITLE: <2-4 word playlist title>
        SUMMARY: <one short sentence describing the playlist>
        MOOD: <comma-separated mood words>
        GENRE: <comma-separated genre words>
        DESCRIPTOR: <comma-separated musical descriptors like tempo, instrumentation, era feel>
        ARTIST: <comma-separated artist names explicitly requested as performers>
        EXCLUDE_ARTIST: <comma-separated artist names the user wants excluded>
        If the request names an artist, list it under ARTIST only when the user wants songs BY or WITH that artist — never for "similar to" requests.
        Known artists for spelling reference: \(artistHints)
        """
        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            var title: String?
            var summary: String?
            var moods: [String] = []
            var genres: [String] = []
            var descriptors: [String] = []
            var artists: [String] = []
            var excluded: [String] = []
            for rawLine in response.content.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                guard let colon = line.firstIndex(of: ":") else { continue }
                let label = line[..<colon].uppercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                guard !value.isEmpty else { continue }
                let items = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if label.hasPrefix("TITLE") {
                    title = value
                } else if label.hasPrefix("SUMMARY") {
                    summary = value
                } else if label.hasPrefix("MOOD") {
                    moods = items
                } else if label.hasPrefix("GENRE") {
                    genres = items
                } else if label.hasPrefix("DESCRIPTOR") {
                    descriptors = items
                } else if label.hasPrefix("EXCLUDE_ARTIST") {
                    excluded = items
                } else if label.hasPrefix("ARTIST") {
                    artists = items
                }
            }
            guard title != nil || !moods.isEmpty || !genres.isEmpty || !artists.isEmpty else { return false }

            interpretation.title = title
            interpretation.summary = summary
            // Soft fields merge additively — model output can only widen soft
            // preferences, never contradict a hard constraint.
            interpretation.intent.moods = dedupe(interpretation.intent.moods + canonicalize(moods))
            interpretation.intent.genres = dedupe(interpretation.intent.genres + canonicalize(genres))
            for descriptor in descriptors.prefix(8) where !interpretation.intent.descriptors.contains(descriptor) {
                interpretation.intent.descriptors.append(descriptor)
            }
            // Model-suggested artists are only adopted when they are not
            // already excluded and not already required; they join the
            // unresolved list so canonical resolution still decides.
            for artist in artists.prefix(3) {
                let folded = MIENameMatcher.normalize(artist)
                guard !folded.isEmpty else { continue }
                let alreadyKnown = interpretation.intent.artistRequirements.contains { MIENameMatcher.normalize($0.name) == folded }
                    || interpretation.intent.excludedArtistNames.contains { MIENameMatcher.normalize($0) == folded }
                    || interpretation.unresolvedArtistNames.contains { MIENameMatcher.normalize($0) == folded }
                if !alreadyKnown {
                    interpretation.unresolvedArtistNames.append(artist)
                }
            }
            for artist in excluded.prefix(3) {
                let folded = MIENameMatcher.normalize(artist)
                guard !folded.isEmpty else { continue }
                if !interpretation.intent.excludedArtistNames.contains(where: { MIENameMatcher.normalize($0) == folded }) {
                    interpretation.intent.excludedArtistNames.append(artist)
                }
            }
            interpretation.intent.usedFoundationModels = true
            return true
        } catch {
            return false
        }
    }

    private static func dedupe(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func canonicalize(_ words: [String]) -> [String] {
        var combined: [String: String] = [:]
        for (alias, canonical) in MIELexicon.moods { combined[alias] = canonical }
        for (alias, canonical) in MIELexicon.genres { combined[alias] = canonical }
        return words.compactMap { word in
            let folded = word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            return combined[folded]
        }
    }
    #endif
}

/// The merged interpretation: deterministic intent plus optional model
/// enrichment and a suggested title/summary.
public struct MIEInterpretation: Sendable {
    public var intent: MIEGenerationIntent
    public var unresolvedArtistNames: [String]
    public var title: String?
    public var summary: String?
    public var usedModel: Bool = false

    public init(intent: MIEGenerationIntent, unresolvedArtistNames: [String] = []) {
        self.intent = intent
        self.unresolvedArtistNames = unresolvedArtistNames
    }
}
