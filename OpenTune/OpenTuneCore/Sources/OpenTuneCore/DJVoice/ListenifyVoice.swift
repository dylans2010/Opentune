import Foundation

public struct ListenifyVoice: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var languages: [String]
    public var taskCount: Int

    public init(id: String, title: String, languages: [String] = [], taskCount: Int = 0) {
        self.id = id
        self.title = title
        self.languages = languages
        self.taskCount = taskCount
    }

    public var isDefaultVoice: Bool { id == ListenifyVoiceCatalog.defaultVoiceId }
}

public enum ListenifyVoiceCatalog {
    public static let idPrefix = DJVoiceCatalog.listenifyVoiceIdPrefix
    public static let defaultVoiceId = DJVoiceCatalog.listenifyDefaultVoiceId

    public static let defaultVoice = ListenifyVoice(
        id: defaultVoiceId, title: "Listenify",
        languages: ["en-US", "es-ES", "fr-FR", "pt-BR", "ja-JP", "zh-CN", "ko-KR", "hi-IN", "ru-RU"]
    )

    public static let fallbackVoices: [ListenifyVoice] = [
        defaultVoice,
        ListenifyVoice(id: "lf_d7a294afb67c4b458e8a690ca3b2a52d", title: "Explainer", languages: ["en-US"], taskCount: 3_108),
        ListenifyVoice(id: "lf_bf4a01bacf1b43b188c2c13ebdc77166", title: "Marcus — Deep Narrator", languages: ["en-US"], taskCount: 904),
        ListenifyVoice(id: "lf_83c11d47f0424d5b8f7312a21d716714", title: "Calm Morning Reflection", languages: ["en-US"], taskCount: 1_808),
        ListenifyVoice(id: "lf_a754ca8729d642d9a918a42b5b6a77d1", title: "Dave — Australian Male", languages: ["en-US"], taskCount: 1_342),
        ListenifyVoice(id: "lf_d5519a629e3240f3aa3607e12d75b4f0", title: "Calm Morning Walk", languages: ["en-US"], taskCount: 1_040),
        ListenifyVoice(id: "lf_c700b259c8554960b218a7cb275ee565", title: "Jarvis", languages: ["en-US"], taskCount: 1_441),
        ListenifyVoice(id: "lf_0d472141c45549ff993bb70198a3a89e", title: "SleepyCat", languages: ["en-US"], taskCount: 7_403),
        ListenifyVoice(id: "lf_53ac6dc4ad314fed88aa28732ad9c87d", title: "Gabriel — Spanish Narrator", languages: ["es-ES"], taskCount: 4_493),
        ListenifyVoice(id: "lf_35baa16dda644e90b9fd5d199e3a7f91", title: "Mateo Relajado", languages: ["es-ES"], taskCount: 3_622),
        ListenifyVoice(id: "lf_f40c5dc43e7e4e3ba641b6e8b53ad7c2", title: "Brian — Voz Tranquila", languages: ["es-ES"], taskCount: 2_796),
        ListenifyVoice(id: "lf_57392b49b51147af91982783119e238e", title: "Narrador Calmo", languages: ["pt-BR"], taskCount: 2_069),
        ListenifyVoice(id: "lf_3af5ff92767d4bda8b195fe996d71f48", title: "Voix en ligne", languages: ["fr-FR"], taskCount: 935),
        ListenifyVoice(id: "lf_297a6fd278df47c3b9da9bfdf55ac89a", title: "Satoru", languages: ["ja-JP"], taskCount: 169_119),
        ListenifyVoice(id: "lf_d738c70d206149e69f8e3b6fc8af9d96", title: "Jin", languages: ["ja-JP"], taskCount: 107_796),
        ListenifyVoice(id: "lf_35c8e5ae5239435f8d9c26c86802b86d", title: "Misaki", languages: ["ja-JP"], taskCount: 65_279),
        ListenifyVoice(id: "lf_b2d9d8db057042688a5e318b8f405bc2", title: "Kyoko", languages: ["ja-JP"], taskCount: 84_201),
        ListenifyVoice(id: "lf_048222d36be842f199ec8ac71993dce4", title: "金", languages: ["zh-CN"], taskCount: 1_371),
        ListenifyVoice(id: "lf_0781bfe5e1984e8385dcddf123d7c933", title: "林晓夜", languages: ["zh-CN"], taskCount: 1_019),
        ListenifyVoice(id: "lf_1522b08ff8824100b4df795a4d149206", title: "스토리텔러", languages: ["ko-KR"], taskCount: 3_272),
        ListenifyVoice(id: "lf_24e7cbf4121745e7bb3b54d1a0d2be80", title: "शांत स्वर", languages: ["hi-IN"], taskCount: 882),
        ListenifyVoice(id: "lf_9cc4883d4bbe4276bb67584db3cd117b", title: "Спокойный Голос", languages: ["ru-RU"], taskCount: 2_294),
    ]

    public static func voiceId(forReferenceId referenceId: String) -> String {
        let trimmed = referenceId.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix(idPrefix) ? trimmed : idPrefix + trimmed
    }

    public static func referenceId(forVoiceId voiceId: String) -> String? {
        guard voiceId.hasPrefix(idPrefix), voiceId != defaultVoiceId else { return nil }
        let raw = String(voiceId.dropFirst(idPrefix.count))
        return raw.isEmpty ? nil : raw
    }

    public static func entry(for voiceId: String, in voices: [ListenifyVoice] = fallbackVoices) -> ListenifyVoice? {
        voices.first { $0.id == voiceId }
    }

    public static func displayName(for voiceId: String, in voices: [ListenifyVoice] = fallbackVoices) -> String {
        entry(for: voiceId, in: voices)?.title ?? voiceId
    }

    public static func language(forVoiceId voiceId: String, in voices: [ListenifyVoice] = fallbackVoices) -> String? {
        entry(for: voiceId, in: voices)?.languages.first
    }

    /// Canonical grouping code for a raw API language value. The catalog
    /// endpoint returns a mix of ISO 639 codes ("en", "en-US"), underscored
    /// variants and full English names ("english") — every form of a language
    /// must group under one picker entry.
    public static func normalizedLanguageCode(for language: String) -> String {
        let lowered = language.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        let parts = lowered.components(separatedBy: CharacterSet(charactersIn: ",;/"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for part in parts {
            if let mapped = languageNameToCode[part] { return mapped }
        }
        let first = parts.first ?? lowered
        let base = first.split(separator: "-").first.map(String.init) ?? first
        return base.isEmpty ? lowered : base
    }

    public static func languageDisplayName(for language: String) -> String {
        let code = normalizedLanguageCode(for: language)
        if let curated = languageDisplayNames[code] { return curated }
        if let localized = Locale.current.localizedString(forLanguageCode: code), localized != code {
            return localized
        }
        return language
    }

    private static let languageDisplayNames: [String: String] = [
        "en": "English", "es": "Spanish", "fr": "French", "pt": "Portuguese",
        "ja": "Japanese", "zh": "Mandarin", "ko": "Korean", "hi": "Hindi",
        "ru": "Russian", "de": "German", "it": "Italian", "tr": "Turkish",
        "vi": "Vietnamese", "ar": "Arabic", "nl": "Dutch", "pl": "Polish",
        "sv": "Swedish", "th": "Thai", "id": "Indonesian",
    ]

    private static let languageNameToCode: [String: String] = [
        "english": "en", "spanish": "es", "french": "fr", "german": "de",
        "japanese": "ja", "chinese": "zh", "mandarin": "zh", "cantonese": "zh",
        "korean": "ko", "portuguese": "pt", "russian": "ru", "hindi": "hi",
        "italian": "it", "arabic": "ar", "dutch": "nl", "polish": "pl",
        "swedish": "sv", "thai": "th", "turkish": "tr", "vietnamese": "vi",
        "indonesian": "id", "ukrainian": "uk", "norwegian": "no", "danish": "da",
        "finnish": "fi", "czech": "cs", "greek": "el", "hebrew": "he",
        "romanian": "ro", "hungarian": "hu", "bengali": "bn", "tamil": "ta",
        "telugu": "te", "urdu": "ur", "persian": "fa", "farsi": "fa",
        "malay": "ms", "filipino": "fil", "tagalog": "tl",
    ]
}
