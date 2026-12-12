import Foundation
import NaturalLanguage

struct CleanMusicDetection: Hashable, Sendable {
    var range: NSRange
    var tokenRange: Range<Int>
    var text: String
    var category: CleanMusicCategory
    var confidence: Double
    var source: String
}

struct CleanMusicLexiconEntry: Hashable, Sendable {
    var phrase: String
    var category: CleanMusicCategory
    var severity: Double
    var languages: Set<String>

    var normalizedTokens: [String] {
        phrase.split(separator: " ").map { CleanMusicTextNormalizer.normalize(String($0)) }.filter { !$0.isEmpty }
    }
}

enum CleanMusicTextNormalizer {
    static func normalize(_ input: String) -> String {
        let folded = input.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var out = ""
        out.reserveCapacity(folded.count)
        var previous: Character?
        var repeats = 0
        for scalar in folded.unicodeScalars {
            guard scalar.properties.isAlphabetic || CharacterSet.decimalDigits.contains(scalar) || scalar == "!" || scalar == "@" || scalar == "$" else { continue }
            var char = Character(scalar)
            switch char {
            case "0": char = "o"
            case "1", "!": char = "i"
            case "3": char = "e"
            case "4", "@": char = "a"
            case "5", "$": char = "s"
            case "7": char = "t"
            case "8": char = "b"
            default: break
            }
            if char == previous {
                repeats += 1
            } else {
                repeats = 0
                previous = char
            }
            if repeats < 2 { out.append(char) }
        }
        return out
    }

    static func compact(_ input: String) -> String {
        normalize(input).filter { $0.isLetter || $0.isNumber }
    }
}

enum CleanMusicLexicon {
    static let version = 1

    static let entries: [CleanMusicLexiconEntry] = {
        func e(_ phrase: String, _ category: CleanMusicCategory, _ severity: Double = 0.9, languages: Set<String> = ["en"]) -> CleanMusicLexiconEntry {
            CleanMusicLexiconEntry(phrase: phrase, category: category, severity: severity, languages: languages)
        }
        return [
            // Profanity and vulgar language. These entries exist solely so users can filter them.
            e("fuck", .severeProfanity, 1.0), e("fucking", .severeProfanity, 1.0), e("fucked", .severeProfanity, 0.98),
            e("fucker", .severeProfanity, 1.0), e("motherfucker", .severeProfanity, 1.0), e("motherfucking", .severeProfanity, 1.0),
            e("mf", .severeProfanity, 0.76), e("wtf", .severeProfanity, 0.9), e("stfu", .severeProfanity, 0.92),
            e("shit", .generalProfanity, 0.94), e("shitty", .generalProfanity, 0.9), e("bullshit", .generalProfanity, 0.95),
            e("bitch", .vulgarLanguage, 0.92), e("bitches", .vulgarLanguage, 0.92), e("asshole", .vulgarLanguage, 0.94),
            e("dick", .vulgarLanguage, 0.84), e("pussy", .vulgarLanguage, 0.88), e("cunt", .severeProfanity, 0.98),
            e("whore", .degradingExpressions, 0.9), e("slut", .degradingExpressions, 0.9), e("hoe", .vulgarLanguage, 0.78),
            e("damn", .generalProfanity, 0.72), e("goddamn", .generalProfanity, 0.88), e("hell", .generalProfanity, 0.54),
            e("crap", .generalProfanity, 0.68), e("bastard", .generalProfanity, 0.82), e("piss", .vulgarLanguage, 0.72),
            e("pissed", .vulgarLanguage, 0.68), e("cum", .sexuallyExplicitLanguage, 0.9), e("jizz", .sexuallyExplicitLanguage, 0.9),
            e("orgasm", .sexuallyExplicitLanguage, 0.82), e("sex", .sexuallyExplicitLanguage, 0.58), e("fellatio", .sexuallyExplicitLanguage, 0.92),
            e("blowjob", .sexuallyExplicitLanguage, 0.94), e("handjob", .sexuallyExplicitLanguage, 0.94), e("porn", .sexuallyExplicitLanguage, 0.84),
            e("titties", .sexuallyExplicitLanguage, 0.86), e("boobs", .sexuallyExplicitLanguage, 0.7), e("nude", .sexuallyExplicitLanguage, 0.54),

            // Discriminatory slurs and hateful expression terms.
            e("nigger", .racialSlurs, 1.0), e("nigga", .racialSlurs, 1.0), e("negro", .racialSlurs, 0.72),
            e("coon", .racialSlurs, 0.98), e("spick", .ethnicSlurs, 1.0), e("spic", .ethnicSlurs, 1.0),
            e("wetback", .ethnicSlurs, 1.0), e("beaner", .ethnicSlurs, 1.0), e("chink", .ethnicSlurs, 1.0),
            e("gook", .ethnicSlurs, 1.0), e("kike", .ethnicSlurs, 1.0), e("raghead", .ethnicSlurs, 1.0),
            e("towelhead", .ethnicSlurs, 1.0), e("cracker", .ethnicSlurs, 0.7), e("gringo", .ethnicSlurs, 0.52),
            e("faggot", .homophobicLanguage, 1.0), e("fag", .homophobicLanguage, 0.98), e("dyke", .homophobicLanguage, 0.94),
            e("tranny", .genderDiscrimination, 0.98), e("retard", .derogatoryComments, 0.96), e("retarded", .derogatoryComments, 0.96),
            e("cripple", .derogatoryComments, 0.82), e("kafir", .religiousDiscrimination, 0.82), e("infidel", .religiousDiscrimination, 0.56),

            // Abuse, harassment and threat phrases.
            e("kill yourself", .threateningLanguage, 1.0), e("kys", .threateningLanguage, 0.98),
            e("go die", .threateningLanguage, 0.98), e("i will kill you", .threateningLanguage, 1.0),
            e("i'll kill you", .threateningLanguage, 1.0), e("i am going to kill you", .threateningLanguage, 1.0),
            e("shoot you", .threateningLanguage, 0.94), e("stab you", .threateningLanguage, 0.94),
            e("beat your ass", .threateningLanguage, 0.92), e("you are worthless", .abusiveStatements, 0.94),
            e("you're worthless", .abusiveStatements, 0.94), e("you are useless", .abusiveStatements, 0.9),
            e("you're useless", .abusiveStatements, 0.9), e("shut up", .abusiveStatements, 0.74),
            e("i hate you", .negativeComments, 0.84), e("hate you", .negativeComments, 0.78),
            e("loser", .personalInsults, 0.72), e("stupid", .personalInsults, 0.62), e("idiot", .personalInsults, 0.72),
            e("dumbass", .personalInsults, 0.86), e("moron", .personalInsults, 0.78), e("imbecile", .personalInsults, 0.78),
            e("worthless", .degradingExpressions, 0.72), e("pathetic", .derogatoryComments, 0.58),
            e("ugly bitch", .personalInsults, 0.94), e("fat bitch", .personalInsults, 0.94),
            e("bully", .bullying, 0.46), e("harass", .harassment, 0.52), e("harassing", .harassment, 0.56),

            // Graphic violence and explicit drug references.
            e("behead", .graphicViolentLanguage, 0.9), e("decapitate", .graphicViolentLanguage, 0.9),
            e("dismember", .graphicViolentLanguage, 0.9), e("gore", .graphicViolentLanguage, 0.76),
            e("massacre", .graphicViolentLanguage, 0.72), e("execute you", .threateningLanguage, 0.96),
            e("snort cocaine", .drugReferences, 0.92), e("shoot heroin", .drugReferences, 0.94),
            e("crack cocaine", .drugReferences, 0.88), e("methamphetamine", .drugReferences, 0.84),
            e("meth", .drugReferences, 0.76), e("heroin", .drugReferences, 0.82), e("cocaine", .drugReferences, 0.78),
            e("molly", .drugReferences, 0.62), e("ecstasy", .drugReferences, 0.6), e("xanax", .drugReferences, 0.58),
            e("lean", .drugReferences, 0.48), e("percocet", .drugReferences, 0.64), e("oxycontin", .drugReferences, 0.7),

            // Romance languages.
            e("putain", .generalProfanity, 0.94, languages: ["fr"]), e("merde", .generalProfanity, 0.9, languages: ["fr"]),
            e("salope", .degradingExpressions, 0.92, languages: ["fr"]), e("connard", .personalInsults, 0.9, languages: ["fr"]),
            e("enculer", .severeProfanity, 0.96, languages: ["fr"]), e("pute", .degradingExpressions, 0.92, languages: ["fr"]),
            e("mierda", .generalProfanity, 0.92, languages: ["es"]), e("joder", .severeProfanity, 0.94, languages: ["es"]),
            e("puta", .degradingExpressions, 0.94, languages: ["es"]), e("puto", .vulgarLanguage, 0.9, languages: ["es"]),
            e("cabron", .vulgarLanguage, 0.88, languages: ["es"]), e("pendejo", .personalInsults, 0.9, languages: ["es"]),
            e("chingar", .severeProfanity, 0.94, languages: ["es"]), e("verga", .vulgarLanguage, 0.9, languages: ["es"]),
            e("porra", .generalProfanity, 0.86, languages: ["pt"]), e("caralho", .severeProfanity, 0.92, languages: ["pt"]),
            e("puta", .degradingExpressions, 0.94, languages: ["pt"]), e("merda", .generalProfanity, 0.9, languages: ["pt"]),
            e("cazzo", .severeProfanity, 0.92, languages: ["it"]), e("stronzo", .personalInsults, 0.9, languages: ["it"]),
            e("puttana", .degradingExpressions, 0.94, languages: ["it"]), e("merda", .generalProfanity, 0.9, languages: ["it"]),

            // Germanic and other common languages.
            e("scheisse", .generalProfanity, 0.9, languages: ["de"]), e("fick", .severeProfanity, 0.92, languages: ["de"]),
            e("ficken", .severeProfanity, 0.94, languages: ["de"]), e("hure", .degradingExpressions, 0.92, languages: ["de"]),
            e("arschloch", .vulgarLanguage, 0.94, languages: ["de"]), e("kut", .vulgarLanguage, 0.88, languages: ["nl"]),
            e("hoer", .degradingExpressions, 0.92, languages: ["nl"]), e("kanker", .severeProfanity, 0.88, languages: ["nl"]),
            e("kurwa", .severeProfanity, 0.94, languages: ["pl"]), e("chuj", .vulgarLanguage, 0.92, languages: ["pl"]),
            e("cyka", .generalProfanity, 0.86, languages: ["ru"]), e("blyat", .severeProfanity, 0.94, languages: ["ru"]),
            e("putang ina", .severeProfanity, 0.96, languages: ["tl"]), e("gago", .personalInsults, 0.9, languages: ["tl"]),
            e("bhenchod", .severeProfanity, 0.98, languages: ["hi"]), e("madarchod", .severeProfanity, 0.98, languages: ["hi"]),
            e("chutiya", .personalInsults, 0.92, languages: ["hi"]), e("randi", .degradingExpressions, 0.96, languages: ["hi"]),
            e("kutte", .personalInsults, 0.62, languages: ["hi"]), e("harami", .personalInsults, 0.78, languages: ["hi"]),
        ]
    }()

    static let entriesByTokenCount: [Int: [CleanMusicLexiconEntry]] = {
        Dictionary(grouping: entries.compactMap { entry in
            entry.normalizedTokens.isEmpty ? nil : entry
        }) { $0.normalizedTokens.count }
    }()
}

struct CleanMusicToken: Sendable {
    var text: String
    var normalized: String
    var range: NSRange
    var index: Int
}

final class CleanMusicClassifier: @unchecked Sendable {
    static let shared = CleanMusicClassifier()
    static let classifierVersion = 3

    private static let tokenRegex: NSRegularExpression = {
        // Letters and numbers with intra-word apostrophes. Regex word boundaries deliberately are not used:
        // they are unreliable for the Unicode and mixed-language lyrics this feature handles.
        try! NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:[!@$][\p{L}\p{N}]+)*(?:['’][\p{L}\p{N}]+)?"#)
    }()

    func language(for text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage?.rawValue
    }

    func classify(text: String, configuration: CleanMusicConfiguration, languageHint: String? = nil) -> [CleanMusicDetection] {
        let ns = text as NSString
        guard ns.length > 0 else { return [] }
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return [] }
        let language = languageHint ?? self.language(for: text) ?? "en"
        let categories = configuration.effectiveCategories
        var detections: [CleanMusicDetection] = []
        var coveredTokens = Set<Int>()

        detections.append(contentsOf: customDetections(tokens: tokens, text: text, configuration: configuration, blocked: true))
        for detection in detections {
            for index in detection.tokenRange { coveredTokens.insert(index) }
        }

        let allowedCustom = customDetections(tokens: tokens, text: text, configuration: configuration, blocked: false)
        var allowedTokens = Set<Int>()
        for detection in allowedCustom {
            for index in detection.tokenRange { allowedTokens.insert(index) }
        }

        let maxPhraseLength = CleanMusicLexicon.entriesByTokenCount.keys.max() ?? 1
        for index in tokens.indices {
            for length in stride(from: maxPhraseLength, through: 1, by: -1) {
                let end = index + length
                guard end <= tokens.count else { continue }
                let tokenRange = index..<end
                if tokenRange.contains(where: { coveredTokens.contains($0) || allowedTokens.contains($0) }) { continue }
                guard let entries = CleanMusicLexicon.entriesByTokenCount[length] else { continue }
                let normalized = tokenRange.map { tokens[$0].normalized }
                guard normalized.allSatisfy({ !$0.isEmpty }) else { continue }
                for entry in entries where entry.normalizedTokens == normalized {
                    guard categories.contains(entry.category) else { continue }
                    if !configuration.multilingualFiltering,
                       !entry.languages.contains(language),
                       !entry.languages.contains("en") { continue }
                    let confidence = confidence(for: entry, tokens: Array(tokens[tokenRange]), language: language)
                    guard confidence >= threshold(for: entry.category, sensitivity: configuration.sensitivity) else { continue }
                    let start = tokens[index].range.location
                    let finish = NSMaxRange(tokens[end - 1].range)
                    detections.append(CleanMusicDetection(
                        range: NSRange(location: start, length: finish - start),
                        tokenRange: tokenRange,
                        text: ns.substring(with: NSRange(location: start, length: finish - start)),
                        category: entry.category,
                        confidence: confidence,
                        source: "lexicon"
                    ))
                    for covered in tokenRange { coveredTokens.insert(covered) }
                    break
                }
            }
        }

        detections.append(contentsOf: contextualDetections(text: text, tokens: tokens, configuration: configuration, categories: categories, coveredTokens: coveredTokens.union(allowedTokens)))
        return merge(detections).sorted { $0.range.location < $1.range.location }
    }

    func tokens(in text: String) -> [CleanMusicToken] { tokenize(text) }

    private func tokenize(_ text: String) -> [CleanMusicToken] {
        let ns = text as NSString
        let matches = Self.tokenRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.enumerated().map { index, match in
            let token = ns.substring(with: match.range)
            return CleanMusicToken(text: token, normalized: CleanMusicTextNormalizer.normalize(token), range: match.range, index: index)
        }
    }

    private func customDetections(
        tokens: [CleanMusicToken],
        text: String,
        configuration: CleanMusicConfiguration,
        blocked: Bool
    ) -> [CleanMusicDetection] {
        let rules = blocked ? configuration.blockedRules : configuration.allowedRules
        guard !rules.isEmpty else { return [] }
        var detections: [CleanMusicDetection] = []
        for rule in rules {
            let rawTokens = rule.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            let normalized = rawTokens.map(CleanMusicTextNormalizer.normalize).filter { !$0.isEmpty }
            guard !normalized.isEmpty else { continue }
            if !rule.phraseMatching, normalized.count > 1 {
                // "Single words" treats every whitespace-separated part of the rule independently.
                // Phrase mode, by contrast, requires the parts to appear as one ordered token sequence.
                for (ruleIndex, ruleToken) in normalized.enumerated() {
                    guard ruleIndex < rawTokens.count else { continue }
                    for token in tokens {
                        let matches = rule.exactWords
                            ? token.normalized == ruleToken
                            : token.normalized.contains(ruleToken)
                        let caseMatches = rule.caseSensitive ? token.text == rawTokens[ruleIndex] : true
                        if matches && caseMatches {
                            detections.append(detection(tokens: [token], category: .userDefined, confidence: 1, source: blocked ? "blocked" : "allowed"))
                        }
                    }
                }
                continue
            }
            if normalized.count == 1 {
                for token in tokens {
                    let matches = rule.exactWords
                        ? token.normalized == normalized[0]
                        : token.normalized.contains(normalized[0])
                    let caseMatches = rule.caseSensitive ? token.text == rule.text : true
                    if matches && caseMatches {
                        detections.append(detection(tokens: [token], category: .userDefined, confidence: 1, source: blocked ? "blocked" : "allowed"))
                    }
                }
                continue
            }
            guard normalized.count <= tokens.count else { continue }
            for start in 0...(tokens.count - normalized.count) {
                let range = start..<(start + normalized.count)
                let candidate = range.map { tokens[$0].normalized }
                let candidateMatches = zip(candidate, normalized).allSatisfy { token, ruleToken in
                    rule.exactWords ? token == ruleToken : token.contains(ruleToken)
                }
                guard candidateMatches else { continue }
                if rule.caseSensitive {
                    let nsRange = span(for: Array(tokens[range]))
                    let source = (text as NSString).substring(with: nsRange)
                    guard source == rule.text else { continue }
                }
                detections.append(detection(tokens: Array(tokens[range]), category: .userDefined, confidence: 1, source: blocked ? "blocked" : "allowed"))
            }
        }
        return detections
    }

    private func contextualDetections(
        text: String,
        tokens: [CleanMusicToken],
        configuration: CleanMusicConfiguration,
        categories: Set<CleanMusicCategory>,
        coveredTokens: Set<Int>
    ) -> [CleanMusicDetection] {
        var detections: [CleanMusicDetection] = []
        let normalized = tokens.map(\.normalized)

        func tokenWindowContains(_ sequence: [String], category: CleanMusicCategory, confidence: Double) {
            guard categories.contains(category), !sequence.isEmpty, sequence.count <= tokens.count else { return }
            for start in 0...(tokens.count - sequence.count) {
                let range = start..<(start + sequence.count)
                if range.contains(where: { coveredTokens.contains($0) }) { continue }
                if Array(normalized[range]) == sequence {
                    detections.append(detection(tokens: Array(tokens[range]), category: category, confidence: confidence, source: "context"))
                }
            }
        }

        tokenWindowContains(["you", "are", "a", "bitch"], category: .personalInsults, confidence: 0.95)
        tokenWindowContains(["youre", "a", "bitch"], category: .personalInsults, confidence: 0.95)
        tokenWindowContains(["you", "make", "me", "sick"], category: .negativeComments, confidence: 0.8)
        tokenWindowContains(["nobody", "loves", "you"], category: .abusiveStatements, confidence: 0.9)
        tokenWindowContains(["you", "deserve", "to", "die"], category: .threateningLanguage, confidence: 0.98)

        // Avoid classifying ordinary grief and heartbreak as abuse. These only lower confidence by omission;
        // they do not suppress explicit profanity already found by the lexicon.
        return detections
    }

    private func detection(tokens: [CleanMusicToken], category: CleanMusicCategory, confidence: Double, source: String) -> CleanMusicDetection {
        let nsRange = span(for: tokens)
        return CleanMusicDetection(
            range: nsRange,
            tokenRange: (tokens.first?.index ?? 0)..<((tokens.last?.index ?? 0) + 1),
            text: tokens.map(\.text).joined(separator: " "),
            category: category,
            confidence: confidence,
            source: source
        )
    }

    private func span(for tokens: [CleanMusicToken]) -> NSRange {
        guard let first = tokens.first, let last = tokens.last else { return NSRange(location: 0, length: 0) }
        let end = NSMaxRange(last.range)
        return NSRange(location: first.range.location, length: end - first.range.location)
    }

    private func confidence(for entry: CleanMusicLexiconEntry, tokens: [CleanMusicToken], language: String) -> Double {
        var confidence = entry.severity
        if entry.languages.contains(language) || entry.languages.contains("en") { confidence += 0.02 }
        if tokens.contains(where: { $0.text != $0.text.lowercased() }) { confidence += 0.01 }
        if tokens.contains(where: { token in token.text.count >= 4 && Set(token.text.lowercased()).count <= 2 }) { confidence += 0.02 }
        return min(1, confidence)
    }

    private func threshold(for category: CleanMusicCategory, sensitivity: CleanMusicSensitivity) -> Double {
        switch sensitivity {
        case .minimal: return category == .severeProfanity || category == .racialSlurs || category == .ethnicSlurs ? 0.55 : 0.72
        case .balanced: return 0.58
        case .strict: return 0.52
        case .maximum: return 0.46
        case .custom: return 0.56
        }
    }

    private func merge(_ detections: [CleanMusicDetection]) -> [CleanMusicDetection] {
        let sorted = detections.sorted {
            $0.range.location != $1.range.location
                ? $0.range.location < $1.range.location
                : $0.range.length > $1.range.length
        }
        var result: [CleanMusicDetection] = []
        for detection in sorted {
            if let last = result.last,
               NSIntersectionRange(last.range, detection.range).length > 0 {
                if detection.confidence > last.confidence || detection.range.length > last.range.length {
                    result[result.count - 1] = detection
                }
            } else {
                result.append(detection)
            }
        }
        return result
    }
}
