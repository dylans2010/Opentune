import Foundation

public enum DJVoiceGender: String, Codable, CaseIterable, Sendable {
    case female
    case male

    public var title: String {
        switch self {
        case .female: return "Female"
        case .male: return "Male"
        }
    }
}

public enum DJVoiceAccent: String, Codable, CaseIterable, Sendable {
    case us
    case uk

    public var title: String {
        switch self {
        case .us: return "American"
        case .uk: return "British"
        }
    }
}

public enum DJVoiceAvailability: String, Codable, CaseIterable, Sendable {
    case available
    case requiresModelDownload

    public var title: String {
        switch self {
        case .available: return "Available"
        case .requiresModelDownload: return "Requires voice model download"
        }
    }
}

public struct DJVoiceCatalogEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var displayName: String
    public var language: String
    public var accent: DJVoiceAccent?
    public var gender: DJVoiceGender
    public var isSynthesizableInV1: Bool
    public var availability: DJVoiceAvailability

    public init(
        id: String, displayName: String, language: String, accent: DJVoiceAccent?,
        gender: DJVoiceGender, isSynthesizableInV1: Bool = true,
        availability: DJVoiceAvailability = .requiresModelDownload
    ) {
        self.id = id
        self.displayName = displayName
        self.language = language
        self.accent = accent
        self.gender = gender
        self.isSynthesizableInV1 = isSynthesizableInV1
        self.availability = availability
    }

    public init?(id: String) {
        guard id.count >= 4 else { return nil }
        let languageCode = id[id.startIndex]
        let genderCode = id[id.index(after: id.startIndex)]
        guard id[id.index(id.startIndex, offsetBy: 2)] == "_",
              let language = Self.language(forPrefix: languageCode),
              let gender = DJVoiceGender(code: genderCode) else { return nil }
        let namePart = String(id.dropFirst(3))
        guard !namePart.isEmpty, namePart.allSatisfy({ $0.isLetter }) else { return nil }
        self.init(
            id: id,
            displayName: namePart.prefix(1).uppercased() + String(namePart.dropFirst()),
            language: language,
            accent: DJVoiceAccent(prefix: languageCode),
            gender: gender
        )
    }

    public func resolvedAvailability(modelDownloaded: Bool) -> DJVoiceAvailability {
        guard isSynthesizableInV1 else { return .requiresModelDownload }
        return modelDownloaded ? .available : .requiresModelDownload
    }

    public static func language(forPrefix prefix: Character) -> String? {
        switch prefix {
        case "a": return "en-US"
        case "b": return "en-GB"
        case "e": return "es-ES"
        case "f": return "fr-FR"
        case "h": return "hi-IN"
        case "i": return "it-IT"
        case "j": return "ja-JP"
        case "p": return "pt-BR"
        case "z": return "zh-CN"
        default: return nil
        }
    }

    public static func languageDisplayName(for language: String) -> String {
        switch language {
        case "en-US": return "English (US)"
        case "en-GB": return "English (UK)"
        case "es-ES": return "Spanish"
        case "fr-FR": return "French"
        case "hi-IN": return "Hindi"
        case "it-IT": return "Italian"
        case "ja-JP": return "Japanese"
        case "pt-BR": return "Portuguese (Brazil)"
        case "zh-CN": return "Mandarin"
        default: return ListenifyVoiceCatalog.languageDisplayName(for: language)
        }
    }
}

extension DJVoiceGender {
    init?(code: Character) {
        switch code {
        case "f": self = .female
        case "m": self = .male
        default: return nil
        }
    }
}

extension DJVoiceAccent {
    init?(prefix: Character) {
        switch prefix {
        case "a": self = .us
        case "b": self = .uk
        default: return nil
        }
    }
}

public enum DJVoiceCatalog {
    public static let defaultVoiceId = "af_heart"

    public static let expectedVoiceCount = 54

    public static let voiceIds: [String] = [
        "af_heart", "af_alloy", "af_aoede", "af_bella", "af_jessica", "af_kore", "af_nicole",
        "af_nova", "af_river", "af_sarah", "af_sky",
        "am_adam", "am_echo", "am_eric", "am_fenrir", "am_liam", "am_michael", "am_onyx", "am_puck", "am_santa",
        "bf_alice", "bf_emma", "bf_isabella", "bf_lily",
        "bm_daniel", "bm_fable", "bm_george", "bm_lewis",
        "ef_dora", "em_alex", "em_santa",
        "ff_siwis",
        "hf_alpha", "hf_beta", "hm_omega", "hm_psi",
        "if_sara", "im_nicola",
        "jf_alpha", "jf_gongitsune", "jf_nezumi", "jf_tebukuro", "jm_kumo",
        "zf_xiaobei", "zf_xiaoni", "zf_xiaoxiao", "zf_xiaoyi",
        "zm_yunjian", "zm_yunxi", "zm_yunxia", "zm_yunyang",
        "pf_dora", "pm_alex", "pm_santa",
    ]

    public static let all: [DJVoiceCatalogEntry] = voiceIds.compactMap(DJVoiceCatalogEntry.init(id:))

    public static let languages: [String] = [
        "en-US", "en-GB", "es-ES", "fr-FR", "hi-IN", "it-IT", "ja-JP", "zh-CN", "pt-BR",
    ]

    public static func entry(for id: String) -> DJVoiceCatalogEntry? {
        all.first { $0.id == id }
    }

    public static func contains(id: String) -> Bool {
        entry(for: id) != nil
    }

    public static let listenifyVoiceIdPrefix = "lf_"
    public static let listenifyDefaultVoiceId = "lf_default"

    public static func isListenifyVoiceId(_ id: String) -> Bool {
        id.hasPrefix(listenifyVoiceIdPrefix)
    }

    public static func isSelectableVoiceId(_ id: String) -> Bool {
        contains(id: id) || isListenifyVoiceId(id)
    }

    public static func language(forVoiceId id: String) -> String? {
        entry(for: id)?.language
    }

    public static func voices(forLanguage language: String) -> [DJVoiceCatalogEntry] {
        all.filter { $0.language == language }
    }

    public static func voices(forGender gender: DJVoiceGender) -> [DJVoiceCatalogEntry] {
        all.filter { $0.gender == gender }
    }

    public static func voices(forLanguage language: String, gender: DJVoiceGender) -> [DJVoiceCatalogEntry] {
        all.filter { $0.language == language && $0.gender == gender }
    }

    public static func search(_ query: String) -> [DJVoiceCatalogEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return all }
        return all.filter {
            $0.displayName.lowercased().contains(needle) || $0.id.lowercased().contains(needle)
        }
    }
}
