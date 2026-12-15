import Foundation
import NaturalLanguage
import OpenTuneCore

struct STNSemantics: Codable, Sendable {
    let concepts: Set<String>
    let subtlety: Double
    let progression: Double
    let coherence: Double
    let explicit: Bool
    let impact: Double
    let vector: Data?
    let vectorLanguage: String?
    let ambiguous: Bool
}

enum STNSemanticEngine {
    // Phrase-level cues supplement available sentence embeddings, including indirect speech.
    static let concepts: [String: [String]] = [
        "longing": ["miss", "missing", "without you", "come back", "wish you were", "empty room", "still waiting", "far away", "extraño", "extrañar", "haces falta", "vuelve", "saudade", "tu me manques", "会いたい"],
        "growth": ["changed", "change", "growing", "become", "used to be", "not the same", "new me", "different now", "cambié", "he cambiado", "otra persona", "mudou"],
        "release": ["moving on", "move on", "let go", "walk away", "over you", "goodbye", "finally free", "closed door", "new chapter", "turn the page", "superar", "olvidar", "adiós", "seguir adelante", "adeus"],
        "love": ["love", "romance", "romantic", "kiss", "darling", "heart", "beautiful", "for you", "amor", "corazón", "quiero", "amour", "apaixonado", "사랑", "愛"],
        "memory": ["nostalgia", "nostalgic", "yesterday", "remember", "memories", "childhood", "home", "those days", "recuerdo", "ayer", "souvenir", "lembrar", "思い出"],
        "ambition": ["confidence", "confident", "strong", "champion", "fearless", "unstoppable", "i can", "my own", "fuerte", "seguro", "orgullo", "confiança"],
        "night": ["night", "midnight", "mysterious", "mystery", "dark", "stars", "moon", "dream", "dreams", "secret", "shadow", "noche", "estrellas", "luna", "minuit", "noite", "夜"],
        "drive": ["road", "ride", "highway", "drive", "city lights", "wheels", "carretera", "viaje", "estrada"],
        "loss": ["broken", "gone", "cry", "sad", "tears", "hurt", "lonely", "pain", "alone", "llorar", "solo", "dolor", "triste", "pleurer", "saudade"],
        "celebration": ["party", "dance", "jump", "celebrate", "fiesta", "bailar", "dançar", "fête"],
        "boasting": ["better than", "king", "queen", "number one", "arrogant", "best", "show off", "mejor que"],
        "imagery": ["stars", "oceans", "rain", "storm", "fire", "burn", "waves", "wings", "light", "sun", "sky", "yellow", "lluvia", "mar", "cielo", "fuego", "soleil"]
    ]

    static func title(_ concept: String) -> String? {
        switch concept {
        case "longing": String(localized: "Longing")
        case "growth": String(localized: "Personal growth")
        case "release": String(localized: "Moving on")
        case "love": String(localized: "Love")
        case "memory": String(localized: "Memories")
        case "ambition": String(localized: "Confidence")
        case "night": String(localized: "Night imagery")
        case "drive": String(localized: "On the road")
        case "loss": String(localized: "Loss")
        case "celebration": String(localized: "Celebration")
        case "imagery": String(localized: "Imagery")
        default: nil
        }
    }

    static func normalized(_ text: String) -> String {
        " " + text.lowercased().split { !$0.isLetter }.joined(separator: " ") + " "
    }

    static func tags(_ text: String) -> Set<String> {
        let input = normalized(text)
        return Set(concepts.compactMap { key, phrases in
            phrases.contains { phrase in
                input.contains(" " + phrase + " ") || (phrase.unicodeScalars.first?.value ?? 0 > 0x3000 && input.contains(phrase))
            } ? key : nil
        })
    }

    static func vector(_ text: String, language: String) -> Data? {
        guard !text.isEmpty, let model = NLEmbedding.sentenceEmbedding(for: NLLanguage(rawValue: language)),
              let values = model.vector(for: String(text.prefix(380))),
              let peak = values.map(abs).max(), peak > 0 else { return nil }
        return Data(values.map { UInt8(clamping: Int(($0 / peak * 127).rounded()) + 128) })
    }

    static func similarity(_ lhs: Data?, _ rhs: Data?) -> Double {
        guard let lhs, let rhs, lhs.count == rhs.count else { return 0 }
        var dot = 0.0, a = 0.0, b = 0.0
        for (x, y) in zip(lhs, rhs) {
            let left = Double(x) - 128, right = Double(y) - 128
            dot += left * right
            a += left * left
            b += right * right
        }
        return max(0, dot / max(1, sqrt(a * b)))
    }
}

struct STNLyricsAnalyzer {
    struct STNLine {
        let text: String
        let concepts: Set<String>
        let sentiment: Double
        let explicit: Bool
    }
    let lines: [STNLine]
    let language: String

    init(_ lyrics: [LyricLine], translations: [String: String], language: String?) {
        let tagger = NLTagger(tagSchemes: [.sentimentScore])
        var config = CleanMusicConfiguration()
        config.sensitivity = .strict
        let classifier = CleanMusicClassifier.shared
        var analyzed: [STNLine] = []
        for line in lyrics {
            if Task.isCancelled { break }
            let text = translations[line.text] ?? line.text
            tagger.string = text
            let sentiment = text.isEmpty ? nil : tagger.tag(at: text.startIndex, unit: .paragraph, scheme: .sentimentScore).0
            let explicit = !classifier.classify(text: line.text, configuration: config, languageHint: language).isEmpty
                || (line.text != text && !classifier.classify(text: text, configuration: config).isEmpty)
            analyzed.append(STNLine(text: text, concepts: STNSemanticEngine.tags(text).union(text == line.text ? [] : STNSemanticEngine.tags(line.text)),
                                    sentiment: Double(sentiment?.rawValue ?? "") ?? 0, explicit: explicit))
        }
        self.lines = analyzed
        self.language = translations.isEmpty ? (language ?? "und") :
            (NLLanguageRecognizer.dominantLanguage(for: analyzed.prefix(20).map(\.text).joined(separator: " "))?.rawValue ?? "und")
    }

    func meaning(_ range: Range<Int>, boundary: Bool, repeats: Int, embed: Bool) -> STNSemantics? {
        guard !range.isEmpty, range.upperBound <= lines.count else { return nil }
        let center = lines[range]
        let window = lines[max(0, range.lowerBound - 2)..<min(lines.count, range.upperBound + 2)]
        let themes = center.reduce(into: Set<String>()) { $0.formUnion($1.concepts) }
        let surrounding = window.reduce(into: Set<String>()) { $0.formUnion($1.concepts) }
        var concepts = themes
        // The image alone is ambiguous. Use a nearby subject to ground its meaning.
        let figurative = themes.contains("imagery") && surrounding.count > 1
        if figurative || themes.isEmpty { concepts.formUnion(surrounding) }
        let first = window.first?.sentiment ?? 0, last = window.last?.sentiment ?? 0
        let progression = last - first
        let contradictory = first * last < -0.2 || (concepts.contains("release") && concepts.contains("longing"))
        let ambiguous = contradictory || themes.isEmpty || themes.count > 4
        let coherence = min(1, max(0, (boundary ? 0.76 : 0.5) + (themes.isEmpty ? 0 : 0.2) - (ambiguous ? 0.24 : 0)))
        let intensity = center.map { abs($0.sentiment) }.max() ?? 0
        let impact = STNImpactEngine.score(coherence: coherence, intensity: intensity, repeats: repeats, change: progression)
        let vector = embed ? STNSemanticEngine.vector(window.map(\.text).joined(separator: " "), language: language) : nil
        return STNSemantics(concepts: concepts, subtlety: figurative ? 0.9 : (themes.isEmpty ? 0.55 : 0.25),
                            progression: progression, coherence: coherence, explicit: center.contains(where: \.explicit),
                            impact: impact, vector: vector, vectorLanguage: vector == nil ? nil : language, ambiguous: ambiguous)
    }
}

enum STNImpactEngine {
    static func score(coherence: Double, intensity: Double, repeats: Int, change: Double) -> Double {
        min(1, coherence * 0.4 + intensity * 0.28 + min(0.2, Double(repeats) * 0.06) + min(0.12, abs(change) * 0.15))
    }
}
