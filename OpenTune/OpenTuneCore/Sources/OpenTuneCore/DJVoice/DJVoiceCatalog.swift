import Foundation

// MARK: - Voice catalog
//
// The full v1.0 voice list for the on-device voice model, verified against
// the upstream voice listing (hexgrad/Kokoro-82M, VOICES.md, fetched
// 2026-12-03): 54 voices across 9 languages. Every voice in this catalog is
// synthesizable in v1 — Dylan's decision of 2026-12-03 is a full
// multilingual catalog from day one, not English-first. Availability here
// reflects install/download state of the optional voice model, never
// language: a voice the model can already speak is `.available`, otherwise
// it is `.requiresModelDownload`.
//
// Display data is factual only and derived from the voice id itself: the
// name is the id's name part, the language and accent come from the id's
// language prefix, and the gender comes from the id's gender letter. No
// voice characteristics, quality grades or descriptions are invented — the
// upstream listing's grades are deliberately not carried here.

// MARK: - Gender / accent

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

/// Regional accent, only meaningful for the English voices: `a` voices are
/// American English, `b` voices are British English. Non-English voices
/// have no accent value; their language tag carries the region instead.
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

// MARK: - Availability

/// Whether a catalog voice can be spoken right now. This is install state,
/// not language: the voice model is an optional on-demand download, and the
/// DJ works without it, so a voice is `.available` only once the model is
/// on the device.
public enum DJVoiceAvailability: String, Codable, CaseIterable, Sendable {
    /// The voice model is downloaded and the voice can be spoken.
    case available
    /// The voice model still needs to be downloaded before this voice speaks.
    case requiresModelDownload

    public var title: String {
        switch self {
        case .available: return "Available"
        case .requiresModelDownload: return "Requires voice model download"
        }
    }
}

// MARK: - Catalog entry

public struct DJVoiceCatalogEntry: Codable, Hashable, Sendable, Identifiable {
    /// The upstream voice id, e.g. `af_heart`. This is the stable identity.
    public var id: String
    /// Display name derived from the id, e.g. `af_heart` -> "Heart".
    public var displayName: String
    /// BCP 47 language tag derived from the id prefix.
    public var language: String
    /// American/British for the English voices; `nil` otherwise.
    public var accent: DJVoiceAccent?
    public var gender: DJVoiceGender
    /// Always `true` for every catalog voice in v1 (full multilingual
    /// catalog, Dylan's decision of 2026-12-03).
    public var isSynthesizableInV1: Bool
    /// Resting availability. The catalog ships with the model not yet
    /// downloaded, so entries start at `.requiresModelDownload`; resolve
    /// the live value with `resolvedAvailability(modelDownloaded:)`.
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

    /// Builds an entry from a voice id, deriving display name, language,
    /// accent and gender from the id. Returns `nil` for ids that do not
    /// follow the `<language><gender>_<name>` shape with a known prefix.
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

    /// The live availability for this voice given whether the voice model
    /// is downloaded on this device. Slice A owns download state; callers
    /// pass it in rather than the catalog reading engine state.
    public func resolvedAvailability(modelDownloaded: Bool) -> DJVoiceAvailability {
        guard isSynthesizableInV1 else { return .requiresModelDownload }
        return modelDownloaded ? .available : .requiresModelDownload
    }

    /// BCP 47 language tag for a voice-id language prefix.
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

    /// Short user-facing language name for a language tag in this catalog.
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
        default: return language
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

// MARK: - Catalog

public enum DJVoiceCatalog {
    /// The default voice for new profiles.
    public static let defaultVoiceId = "af_heart"

    /// The voice count the v1.0 upstream listing carries. `all` is built
    /// from `voiceIds` below; if the two ever disagree, an entry failed to
    /// parse and the catalog is incomplete.
    public static let expectedVoiceCount = 54

    /// Every verified v1.0 voice id, grouped by language. Taken verbatim
    /// from the upstream VOICES.md listing fetched 2026-12-03.
    public static let voiceIds: [String] = [
        // American English (11 female, 9 male)
        "af_heart", "af_alloy", "af_aoede", "af_bella", "af_jessica", "af_kore", "af_nicole",
        "af_nova", "af_river", "af_sarah", "af_sky",
        "am_adam", "am_echo", "am_eric", "am_fenrir", "am_liam", "am_michael", "am_onyx", "am_puck", "am_santa",
        // British English (4 female, 4 male)
        "bf_alice", "bf_emma", "bf_isabella", "bf_lily",
        "bm_daniel", "bm_fable", "bm_george", "bm_lewis",
        // Spanish (1 female, 2 male)
        "ef_dora", "em_alex", "em_santa",
        // French (1 female)
        "ff_siwis",
        // Hindi (2 female, 2 male)
        "hf_alpha", "hf_beta", "hm_omega", "hm_psi",
        // Italian (1 female, 1 male)
        "if_sara", "im_nicola",
        // Japanese (4 female, 1 male)
        "jf_alpha", "jf_gongitsune", "jf_nezumi", "jf_tebukuro", "jm_kumo",
        // Mandarin (4 female, 4 male)
        "zf_xiaobei", "zf_xiaoni", "zf_xiaoxiao", "zf_xiaoyi",
        "zm_yunjian", "zm_yunxi", "zm_yunxia", "zm_yunyang",
        // Brazilian Portuguese (1 female, 2 male)
        "pf_dora", "pm_alex", "pm_santa",
    ]

    /// All 54 catalog entries, in listing order.
    public static let all: [DJVoiceCatalogEntry] = voiceIds.compactMap(DJVoiceCatalogEntry.init(id:))

    /// Languages present in the catalog, in listing order.
    public static let languages: [String] = [
        "en-US", "en-GB", "es-ES", "fr-FR", "hi-IN", "it-IT", "ja-JP", "zh-CN", "pt-BR",
    ]

    public static func entry(for id: String) -> DJVoiceCatalogEntry? {
        all.first { $0.id == id }
    }

    public static func contains(id: String) -> Bool {
        entry(for: id) != nil
    }

    /// The language tag for a voice id, or `nil` for an unknown id.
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

    /// Case-insensitive match against display name or voice id. An empty
    /// query returns the whole catalog.
    public static func search(_ query: String) -> [DJVoiceCatalogEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return all }
        return all.filter {
            $0.displayName.lowercased().contains(needle) || $0.id.lowercased().contains(needle)
        }
    }
}
