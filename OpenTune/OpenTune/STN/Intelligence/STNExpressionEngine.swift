import Foundation
import FoundationModels
import NaturalLanguage

struct STNExpressionSession: Codable, Sendable {
    var request = ""
    var topics = Set<String>()
    var moods = Set<String>()
    var avoid = Set<String>()
    var language: String?
    var subtlety = 0
    var energy = 0
    var emotion = 0
    var obscure = false
    var clean = false
    var instrumental = false
    var excludedArtist: String?
    var excludedSong: String?
    var vector: Data?
    var vectorLanguage: String?

    var context: String {
        let exclusions = avoid.sorted().map { "-" + $0 }
        let dimensions = [language ?? "", String(subtlety), String(energy), String(emotion), String(clean), String(instrumental), String(obscure)]
        return (topics.union(moods).sorted() + exclusions + dimensions).joined(separator: "|")
    }

    func match(_ entry: STNIndexEntry, _ clip: STNSongSegment) -> Double? {
        let track = entry.track
        guard track.id != excludedSong, track.artist != excludedArtist,
              language == nil || language == entry.analysis?.language,
              !clean || (track.song.isExplicit != true && (clip.meaning?.explicit == false || clip.section == .instrumental)),
              !instrumental || clip.section == .instrumental else { return nil }
        let concepts = clip.meaning?.concepts ?? []
        let mood = clip.mood?.rawValue ?? ""
        guard !avoid.contains(mood), avoid.isDisjoint(with: concepts) else { return nil }
        if !topics.isEmpty, let meaning = clip.meaning, meaning.coherence < 0.35 { return nil }
        let coverage = Double(topics.intersection(concepts).count) / Double(max(1, topics.count))
        let similarity = vectorLanguage == clip.meaning?.vectorLanguage ?
            STNSemanticEngine.similarity(vector, clip.meaning?.vector) : 0
        let moodMatch = moods.contains(mood)
        if !topics.isEmpty && coverage == 0 && similarity < 0.45 && !moodMatch { return nil }
        if topics.isEmpty && !moods.isEmpty && !moodMatch && similarity < 0.45 { return nil }
        let subjects = topics.intersection(["longing", "growth", "release", "love", "ambition", "memory"])
        if !subjects.isEmpty && subjects.isDisjoint(with: concepts) && similarity < 0.45 { return nil }
        if topics.isEmpty && moods.isEmpty && language == nil && energy == 0 && emotion == 0 &&
            subtlety == 0 && !obscure && !clean && !instrumental && excludedSong == nil &&
            excludedArtist == nil && similarity < 0.35 { return nil }
        var score = coverage * 1.15 + similarity + (moodMatch ? 0.8 : 0)
        if let meaning = clip.meaning {
            score += Double(subtlety) * (meaning.subtlety - 0.5)
            score += Double(emotion) * (meaning.impact - 0.5)
            score += meaning.coherence * 0.25 - (meaning.ambiguous ? 0.15 : 0)
        }
        if let level = clip.intensity { score += Double(energy) * (level - 0.5) }
        if obscure { score += track.mainstream == false ? 0.55 : (track.mainstream == true ? -0.55 : 0) }
        return score
    }
}

enum STNExpressionEngine {
    static let languages = ["spanish":"es", "español":"es", "english":"en", "inglés":"en",
                            "french":"fr", "portuguese":"pt", "japanese":"ja", "korean":"ko",
                            "german":"de", "italian":"it", "hindi":"hi", "arabic":"ar"]
    static func interpret(_ text: String, previous: STNExpressionSession?, pick: STNRecommendation?,
                          useModel: Bool = true) async throws -> STNExpressionSession {
        let request = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(400))
        let input = STNSemanticEngine.normalized(request)
        func mentions(_ words: [String]) -> Bool { words.contains { input.contains(" " + $0 + " ") } }
        var tokens = STNSemanticEngine.tags(request)
        for mood in STNMood.allCases where mentions([mood.rawValue]) { tokens.insert(mood.rawValue) }
        for (name, code) in languages where mentions([name]) { tokens.insert("lang-" + code) }
        if mentions(["miss someone","missing someone","extraño a alguien"]) { tokens.insert("longing") }
        if mentions(["subtle","indirect","not obvious","sutil","don t want to make it obvious","without saying"]) { tokens.insert("subtle") }
        if mentions(["explicitly", "direct", "obvious"]) && !tokens.contains("subtle") { tokens.insert("direct") }
        if mentions(["more emotional", "intense"]) { tokens.insert("stronger") }
        if mentions(["different artist", "another artist", "otro artista"]) { tokens.insert("newartist") }
        if mentions(["change the song", "another song","different song","otra canción"]) { tokens.insert("newsong") }
        if mentions(["less mainstream","obscure","underground"]) { tokens.insert("obscure") }
        if mentions(["more energy","upbeat","faster"]) { tokens.insert("higher") }
        if mentions(["less energy","slower","mellow"]) { tokens.insert("lower") }
        if mentions(["less emotional","less intense"]) { tokens.insert("softer") }
        if mentions(["no explicit","without using explicit","clean","without explicit","sin groserías"]) { tokens.insert("clean") }
        if mentions(["instrumental","without lyrics","no words"]) { tokens.insert("instrumental") }
        if mentions(["without sounding arrogant","not arrogant"]) { tokens.insert("avoid-boasting") }
        if mentions(["not sad","isn t necessarily sad","without sadness","not necessarily sad"]) { tokens.formUnion(["avoid-loss","avoid-melancholic"]) }
        if mentions(["moving on","move on"]) { tokens.insert("release") }
        if mentions(["late night drive"]) { tokens.insert("mysterious") }
        let known = Set(STNSemanticEngine.concepts.keys).union(STNMood.allCases.map(\.rawValue))
        let conditions = ProcessInfo.processInfo
        if useModel && !conditions.isLowPowerModeEnabled && conditions.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue &&
            FeatureFlags.isEnabled(FeatureFlags.songToNote), #available(iOS 26.0, *),
            SystemLanguageModel.default.isAvailable {
            let session = LanguageModelSession(instructions: """
                Interpret the intended message of a music request, including indirect and figurative meaning.
                Return only space-separated tags from this list: \(known.sorted().joined(separator: " ")).
                Prefix excluded themes with avoid-. Other permitted tags: subtle direct higher lower softer stronger
                obscure newartist newsong clean instrumental. Use lang- followed by ISO 639-1 only for a requested song language.
                Only return changes explicitly or implicitly requested. Do not answer the user.
                """)
            if let result = try? await session.respond(to: request) {
                let inferred = result.content.lowercased().split { !$0.isLetter && $0 != "-" }.map(String.init)
                tokens.formUnion(inferred.filter { tag in
                    if tag.hasPrefix("lang-") { return languages.values.contains(String(tag.dropFirst(5))) }
                    if tag.hasPrefix("avoid-") { return known.contains(String(tag.dropFirst(6))) }
                    return true
                })
            }
        }
        try Task.checkCancellation()
        var intent = previous ?? STNExpressionSession()
        intent.request = request
        for tag in tokens.sorted() {
            if tag.hasPrefix("lang-"), tag.count == 7 { intent.language = String(tag.suffix(2)) }
            if known.contains(tag) { intent.avoid.remove(tag) }
            if STNMood(rawValue: tag) != nil { intent.moods.insert(tag) }
            if STNSemanticEngine.concepts[tag] != nil { intent.topics.insert(tag) }
        }
        for tag in tokens where tag.hasPrefix("avoid-") {
            let negative = String(tag.dropFirst(6))
            intent.avoid.insert(negative)
            intent.topics.remove(negative)
            intent.moods.remove(negative)
        }
        if tokens.contains("direct") { intent.subtlety = -1 }
        if tokens.contains("subtle") { intent.subtlety = 1 }
        if tokens.contains("higher") { intent.energy = 1 }
        if tokens.contains("lower") { intent.energy = -1 }
        if tokens.contains("stronger") { intent.emotion = 1 }
        if tokens.contains("softer") { intent.emotion = -1 }
        if tokens.contains("newartist") { intent.excludedArtist = pick?.track.artist }
        if tokens.contains("newsong") { intent.excludedSong = pick?.id }
        intent.clean = intent.clean || tokens.contains("clean")
        intent.instrumental = intent.instrumental || tokens.contains("instrumental")
        intent.obscure = intent.obscure || tokens.contains("obscure")
        if previous == nil || !tokens.isDisjoint(with: known) {
            let language = NLLanguageRecognizer.dominantLanguage(for: request)?.rawValue ?? "en"
            intent.vectorLanguage = language
            intent.vector = STNSemanticEngine.vector(request, language: language)
        }
        return intent
    }
}
