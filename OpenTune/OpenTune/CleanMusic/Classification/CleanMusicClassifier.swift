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
}

enum CleanMusicLexicon {
    static let version = 3

    /// The curated core lexicon. The compiled catalog (CleanMusic/Resources/cmcatalog.cmcat,
    /// built by tools/cm_catalog) already contains every entry here plus licensed multilingual
    /// sources and generated variants — this list is the fallback when the compiled resource
    /// is missing, and the seed source the catalog is generated from.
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

            // Broader English profanity, its inflections and its common misspellings. A word hidden
            // with a star loses the star in normalization, so the short form is listed too.
            e("fucks", .severeProfanity, 0.98), e("fuckin", .severeProfanity, 0.98), e("fuk", .severeProfanity, 0.96),
            e("fukin", .severeProfanity, 0.96), e("fuking", .severeProfanity, 0.96), e("fkn", .severeProfanity, 0.94),
            e("fck", .severeProfanity, 0.94), e("fckin", .severeProfanity, 0.94), e("fcking", .severeProfanity, 0.94),
            e("fckr", .severeProfanity, 0.92), e("phuck", .severeProfanity, 0.94), e("phuking", .severeProfanity, 0.92),
            e("motherfuckers", .severeProfanity, 1.0), e("motherfuckin", .severeProfanity, 1.0),
            e("motherfucker", .severeProfanity, 1.0), e("mothafucka", .severeProfanity, 1.0),
            e("mfers", .severeProfanity, 0.9), e("mfer", .severeProfanity, 0.88),
            e("shits", .generalProfanity, 0.92), e("shitting", .generalProfanity, 0.94),
            e("shithead", .generalProfanity, 0.96), e("shitheads", .generalProfanity, 0.96),
            e("shyt", .generalProfanity, 0.92), e("shite", .generalProfanity, 0.88), e("sht", .generalProfanity, 0.86),
            e("apeshit", .generalProfanity, 0.9), e("horseshit", .generalProfanity, 0.92),
            e("dipshit", .generalProfanity, 0.94), e("dipshits", .generalProfanity, 0.94),
            e("cunts", .severeProfanity, 0.98), e("twat", .severeProfanity, 0.94), e("twats", .severeProfanity, 0.94),
            e("prick", .vulgarLanguage, 0.82), e("pricks", .vulgarLanguage, 0.82),
            e("wanker", .vulgarLanguage, 0.92), e("wankers", .vulgarLanguage, 0.92), e("wank", .vulgarLanguage, 0.86),
            e("tosser", .vulgarLanguage, 0.9), e("bollocks", .vulgarLanguage, 0.92), e("bugger", .vulgarLanguage, 0.82),
            e("dickhead", .vulgarLanguage, 0.96), e("dickheads", .vulgarLanguage, 0.96),
            e("dicks", .vulgarLanguage, 0.86), e("asshat", .vulgarLanguage, 0.92), e("asshats", .vulgarLanguage, 0.92),
            e("jackass", .vulgarLanguage, 0.88), e("asswipe", .vulgarLanguage, 0.94), e("arsehole", .vulgarLanguage, 0.94),
            e("arse", .vulgarLanguage, 0.7), e("asses", .vulgarLanguage, 0.66), e("bitchy", .vulgarLanguage, 0.86),
            e("bitching", .vulgarLanguage, 0.9), e("btch", .vulgarLanguage, 0.9), e("bich", .vulgarLanguage, 0.9),
            e("biatch", .vulgarLanguage, 0.92), e("sonofabitch", .vulgarLanguage, 0.96),
            e("bastards", .generalProfanity, 0.84), e("goddamnit", .generalProfanity, 0.88),
            e("goddammit", .generalProfanity, 0.88), e("dammit", .generalProfanity, 0.8),
            e("pissing", .vulgarLanguage, 0.74), e("pissoff", .vulgarLanguage, 0.8),
            e("cocks", .vulgarLanguage, 0.88), e("cocksucker", .severeProfanity, 0.98),
            e("dildo", .vulgarLanguage, 0.88), e("penis", .vulgarLanguage, 0.72), e("vagina", .vulgarLanguage, 0.72),
            e("horny", .sexuallyExplicitLanguage, 0.7), e("masturbate", .sexuallyExplicitLanguage, 0.9),
            e("masturbating", .sexuallyExplicitLanguage, 0.9), e("masturbation", .sexuallyExplicitLanguage, 0.9),
            e("sperm", .sexuallyExplicitLanguage, 0.82), e("semen", .sexuallyExplicitLanguage, 0.82),
            e("nipples", .sexuallyExplicitLanguage, 0.7), e("erotic", .sexuallyExplicitLanguage, 0.62),
            e("onlyfans", .sexuallyExplicitLanguage, 0.8), e("nudes", .sexuallyExplicitLanguage, 0.7),
            e("strip club", .sexuallyExplicitLanguage, 0.76),

            // Wider slur coverage, including the short forms left when a letter is starred out.
            e("niggas", .racialSlurs, 1.0), e("niggers", .racialSlurs, 1.0), e("niga", .racialSlurs, 0.9),
            e("ngga", .racialSlurs, 0.92), e("nigglet", .racialSlurs, 0.98), e("niglet", .racialSlurs, 0.98),
            e("coons", .racialSlurs, 0.98), e("darkie", .racialSlurs, 0.96), e("sambo", .racialSlurs, 0.9),
            e("pickaninny", .racialSlurs, 0.98), e("porch monkey", .racialSlurs, 0.98),
            e("jungle bunny", .racialSlurs, 0.98), e("moon cricket", .racialSlurs, 0.98),
            e("gooks", .ethnicSlurs, 1.0), e("kikes", .ethnicSlurs, 1.0), e("chinks", .ethnicSlurs, 1.0),
            e("spics", .ethnicSlurs, 1.0), e("wetbacks", .ethnicSlurs, 1.0), e("beaners", .ethnicSlurs, 1.0),
            e("ragheads", .ethnicSlurs, 1.0), e("towelheads", .ethnicSlurs, 1.0),
            e("sandnigger", .ethnicSlurs, 1.0), e("sandniggers", .ethnicSlurs, 1.0),
            e("paki", .ethnicSlurs, 0.9), e("pakis", .ethnicSlurs, 0.9), e("wop", .ethnicSlurs, 0.84),
            e("dago", .ethnicSlurs, 0.84), e("polack", .ethnicSlurs, 0.84), e("redskin", .ethnicSlurs, 0.9),
            e("injun", .ethnicSlurs, 0.86), e("half breed", .ethnicSlurs, 0.8),
            e("faggots", .homophobicLanguage, 1.0), e("fags", .homophobicLanguage, 0.98),
            e("fagot", .homophobicLanguage, 1.0), e("fagg", .homophobicLanguage, 0.94),
            e("dykes", .homophobicLanguage, 0.94), e("trannies", .genderDiscrimination, 0.98),
            e("shemale", .genderDiscrimination, 0.96), e("retards", .derogatoryComments, 0.96),
            e("spastic", .derogatoryComments, 0.86), e("mongoloid", .derogatoryComments, 0.9),
            e("window licker", .derogatoryComments, 0.9),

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

            // Contextual expressions that only read as abusive as a phrase.
            e("you are a bitch", .personalInsults, 0.95), e("youre a bitch", .personalInsults, 0.95),
            e("you make me sick", .negativeComments, 0.8), e("nobody loves you", .abusiveStatements, 0.9),
            e("you deserve to die", .threateningLanguage, 0.98),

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
}

final class CleanMusicClassifier: @unchecked Sendable {
    static let shared = CleanMusicClassifier()
    static let classifierVersion = 6

    /// Dominant-language hint for a block of lyrics. Language is a song-level property, so this
    /// is called once per document (first dozen lines), never per line — per-line recognition
    /// was the single largest cost in the old pipeline.
    func language(for text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage?.rawValue
    }

    /// Every filtered expression in one line. All detection runs inside CM_RUN_CATALOG
    /// (tokenization, Unicode folding, catalog and contextual phrases, custom rules) in a
    /// single call; Swift keeps only the policy: enabled categories and sensitivity thresholds.
    func classify(text: String, configuration: CleanMusicConfiguration, languageHint: String? = nil) -> [CleanMusicDetection] {
        guard !text.isEmpty else { return [] }
        let categories = configuration.effectiveCategories
        let detections = CMCatalogEngine.shared.detections(
            in: text,
            language: languageHint ?? "",
            configuration: configuration
        ).filter { detection in
            guard categories.contains(detection.category) else { return false }
            return detection.confidence >= threshold(for: detection.category, sensitivity: configuration.sensitivity)
        }
        return merge(detections).sorted { $0.range.location < $1.range.location }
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
