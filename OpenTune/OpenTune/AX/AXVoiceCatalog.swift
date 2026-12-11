import Foundation
import OpenTuneCore

enum AXVoiceCatalog {
    static var isEnabled: Bool { FeatureFlags.isEnabled(FeatureFlags.voiceCatalog) }

    static func localizedName(for voice: ListenifyVoice) -> String {
        guard isEnabled else { return voice.title }
        return AXVoiceLocalizedNameString.name(for: voice)
    }

    static func localizedName(forVoiceId voiceId: String, in voices: [ListenifyVoice]) -> String? {
        guard isEnabled, let voice = voices.first(where: { $0.id == voiceId }) else { return nil }
        return AXVoiceLocalizedNameString.name(for: voice)
    }

    @MainActor
    static func displayName(for voiceId: String) -> String {
        if isEnabled, let name = localizedName(forVoiceId: voiceId, in: ListenifyVoiceService.shared.catalog) {
            return name
        }
        return ListenifyVoiceService.shared.displayName(for: voiceId)
    }
}

enum AXVoiceLocalizedNameString {
    static func name(for voice: ListenifyVoice) -> String {
        let key = voice.id
        if let curated = curatedNames[key] { return curated }
        let language = voice.languages.first ?? "en-US"
        let pool = namePool(for: language)
        let index = stableIndex(for: key, count: pool.count)
        return pool[index]
    }

    private static func stableIndex(for key: String, count: Int) -> Int {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in key.utf8 {
            hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
        return Int(hash % UInt64(max(1, count)))
    }

    private static func namePool(for language: String) -> [String] {
        switch language {
        case "es-ES", "es-MX": return spanishNames
        case "pt-BR", "pt-PT": return portugueseNames
        case "fr-FR": return frenchNames
        case "de-DE": return germanNames
        case "it-IT": return italianNames
        case "ja-JP": return japaneseNames
        case "ko-KR": return koreanNames
        case "zh-CN", "zh-TW", "zh-HK": return mandarinNames
        case "hi-IN": return hindiNames
        case "ru-RU": return russianNames
        case "ar-SA": return arabicNames
        case "nl-NL": return dutchNames
        case "sv-SE": return swedishNames
        case "pl-PL": return polishNames
        case "tr-TR": return turkishNames
        case "vi-VN": return vietnameseNames
        case "id-ID": return indonesianNames
        case "th-TH": return thaiNames
        default: return englishNames
        }
    }

    private static let curatedNames: [String: String] = [
        DJVoiceCatalog.listenifyDefaultVoiceId: "DJ Luna",
    ]

    private static let englishNames = [
        "Ava", "Noah", "Maya", "Ethan", "Ruby", "Jasper", "Ivy", "Felix",
        "Nora", "Silas", "Willow", "Hugo", "Stella", "Oscar", "Luna", "Miles",
        "Cleo", "Jude", "Hazel", "Beau", "Sage", "Otis", "Wren", "Theo",
    ]
    private static let spanishNames = [
        "Lucía", "Mateo", "Sofía", "Diego", "Valeria", "Bruno", "Carmen", "Andrés",
        "Elena", "Rafael", "Isabela", "Marco", "Paloma", "Nico", "Alba", "Iker",
    ]
    private static let portugueseNames = [
        "Mariana", "Thiago", "Beatriz", "Caio", "Helena", "Ravi", "Alice", "Enzo",
        "Luana", "Davi", "Clara", "Bento",
    ]
    private static let frenchNames = [
        "Camille", "Louis", "Chloé", "Hugo", "Léa", "Jules", "Manon", "Théo",
        "Inès", "Gabriel", "Rose", "Noé",
    ]
    private static let germanNames = [
        "Lena", "Finn", "Emilia", "Jonas", "Mia", "Leon", "Clara", "Paul",
        "Greta", "Anton",
    ]
    private static let italianNames = [
        "Giulia", "Lorenzo", "Aurora", "Matteo", "Bianca", "Dante", "Chiara", "Elio",
        "Vittoria", "Nico",
    ]
    private static let japaneseNames = [
        "Sakura", "Ren", "Hana", "Kaito", "Yui", "Sora", "Mei", "Haruto",
        "Aoi", "Riku",
    ]
    private static let koreanNames = [
        "Jimin", "Hana", "Junho", "Sora", "Minho", "Yuna", "Dae", "Nari",
    ]
    private static let mandarinNames = [
        "Mei", "Wei", "Lian", "Jun", "Xin", "Hao", "Yan", "Chen",
        "Lin", "Bo",
    ]
    private static let hindiNames = [
        "Priya", "Arjun", "Meera", "Rohan", "Anaya", "Vikram", "Kavya", "Dev",
    ]
    private static let russianNames = [
        "Anya", "Dmitri", "Katya", "Nikolai", "Mila", "Sasha", "Vera", "Lev",
    ]
    private static let arabicNames = [
        "Layla", "Omar", "Noor", "Khalid", "Amira", "Tariq", "Yasmin", "Zaid",
    ]
    private static let dutchNames = [
        "Sanne", "Bram", "Lieke", "Jasper", "Fleur", "Daan", "Iris", "Ruben",
    ]
    private static let swedishNames = [
        "Astrid", "Erik", "Freja", "Nils", "Saga", "Oskar", "Elin", "Vidar",
    ]
    private static let polishNames = [
        "Zofia", "Kuba", "Maja", "Piotr", "Lena", "Marek", "Ola", "Kaz",
    ]
    private static let turkishNames = [
        "Elif", "Emre", "Zeynep", "Kaan", "Deniz", "Mert", "Aylin", "Baran",
    ]
    private static let vietnameseNames = [
        "Linh", "Minh", "Hoa", "Duc", "Mai", "Khanh", "An", "Tuan",
    ]
    private static let indonesianNames = [
        "Putri", "Bima", "Sari", "Agus", "Dewi", "Raka", "Ayu", "Galih",
    ]
    private static let thaiNames = [
        "Malee", "Anan", "Nida", "Chai", "Fah", "Kiet", "Nok", "Pree",
    ]
}
