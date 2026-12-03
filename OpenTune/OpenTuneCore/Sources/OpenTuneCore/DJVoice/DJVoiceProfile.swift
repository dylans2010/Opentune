import Foundation

// MARK: - Voice profile types
//
// The profile is the listener's durable DJ voice setup: which voice speaks,
// how it sounds, and how much it talks. The voice-model toggle
// ("Use Voice Model for DJ", key `djvoice.useVoiceModel`) is deliberately
// NOT part of the profile — it is a global DJ setting owned by slice A,
// default OFF, and the DJ works without the model.
//
// No user-facing string in this file names the model: profile names and
// descriptions use generic copy only.

// MARK: - Personality

public enum DJPersonality: String, Codable, CaseIterable, Sendable {
    case natural, energetic, relaxed, lateNight, professional, radioHost, minimal, conversational, discovery, humorous, enthusiastic, informative, custom

    public var title: String {
        switch self {
        case .natural: return "Natural"
        case .energetic: return "Energetic"
        case .relaxed: return "Relaxed"
        case .lateNight: return "Late Night"
        case .professional: return "Professional"
        case .radioHost: return "Radio Host"
        case .minimal: return "Minimal"
        case .conversational: return "Conversational"
        case .discovery: return "Discovery"
        case .humorous: return "Humorous"
        case .enthusiastic: return "Enthusiastic"
        case .informative: return "Informative"
        case .custom: return "Custom"
        }
    }
}

// MARK: - Processing

public enum DJVoiceProcessingPreset: String, Codable, CaseIterable, Sendable {
    case natural, warm, clear, deep, bright, soft, studio, broadcast, radio, lateNight, custom

    public var title: String {
        switch self {
        case .natural: return "Natural"
        case .warm: return "Warm"
        case .clear: return "Clear"
        case .deep: return "Deep"
        case .bright: return "Bright"
        case .soft: return "Soft"
        case .studio: return "Studio"
        case .broadcast: return "Broadcast"
        case .radio: return "Radio"
        case .lateNight: return "Late Night"
        case .custom: return "Custom"
        }
    }

    /// The processing values a preset stands for. `.custom` has no fixed
    /// values — the profile's own `processing` is used as-is.
    public func config() -> DJVoiceProcessingConfig? {
        switch self {
        case .natural: return .default
        case .warm: return DJVoiceProcessingConfig(pitchSemitones: -0.5, gainDb: 0, eqLowDb: 2, eqMidDb: 0, eqHighDb: -1, compressionRatio: 2, reverbMix: 0.08, normalizationEnabled: true, radioStyle: false)
        case .clear: return DJVoiceProcessingConfig(pitchSemitones: 0, gainDb: 0, eqLowDb: -1, eqMidDb: 1.5, eqHighDb: 2, compressionRatio: 2.5, reverbMix: 0.02, normalizationEnabled: true, radioStyle: false)
        case .deep: return DJVoiceProcessingConfig(pitchSemitones: -2, gainDb: 1, eqLowDb: 3, eqMidDb: 0, eqHighDb: -2, compressionRatio: 2, reverbMix: 0.05, normalizationEnabled: true, radioStyle: false)
        case .bright: return DJVoiceProcessingConfig(pitchSemitones: 1, gainDb: 0, eqLowDb: -2, eqMidDb: 1, eqHighDb: 3, compressionRatio: 2, reverbMix: 0.02, normalizationEnabled: true, radioStyle: false)
        case .soft: return DJVoiceProcessingConfig(pitchSemitones: 0, gainDb: -1, eqLowDb: 0, eqMidDb: 0, eqHighDb: -1.5, compressionRatio: 1.5, reverbMix: 0.12, normalizationEnabled: true, radioStyle: false)
        case .studio: return DJVoiceProcessingConfig(pitchSemitones: 0, gainDb: 0, eqLowDb: 0, eqMidDb: 0, eqHighDb: 0, compressionRatio: 3, reverbMix: 0, normalizationEnabled: true, radioStyle: false)
        case .broadcast: return DJVoiceProcessingConfig(pitchSemitones: 0, gainDb: 1.5, eqLowDb: 1, eqMidDb: 2, eqHighDb: 1, compressionRatio: 4, reverbMix: 0, normalizationEnabled: true, radioStyle: true)
        case .radio: return DJVoiceProcessingConfig(pitchSemitones: 0, gainDb: 1, eqLowDb: 1.5, eqMidDb: 1, eqHighDb: 0.5, compressionRatio: 3.5, reverbMix: 0.06, normalizationEnabled: true, radioStyle: true)
        case .lateNight: return DJVoiceProcessingConfig(pitchSemitones: -1, gainDb: -1, eqLowDb: 1, eqMidDb: 0, eqHighDb: -2, compressionRatio: 1.5, reverbMix: 0.15, normalizationEnabled: true, radioStyle: false)
        case .custom: return nil
        }
    }
}

public struct DJVoiceProcessingConfig: Codable, Equatable, Sendable {
    public var pitchSemitones: Double
    public var gainDb: Double
    public var eqLowDb: Double
    public var eqMidDb: Double
    public var eqHighDb: Double
    public var compressionRatio: Double
    public var reverbMix: Double
    public var normalizationEnabled: Bool
    public var radioStyle: Bool

    public static let `default` = DJVoiceProcessingConfig()

    public init(
        pitchSemitones: Double = 0,
        gainDb: Double = 0,
        eqLowDb: Double = 0,
        eqMidDb: Double = 0,
        eqHighDb: Double = 0,
        compressionRatio: Double = 2,
        reverbMix: Double = 0,
        normalizationEnabled: Bool = true,
        radioStyle: Bool = false
    ) {
        self.pitchSemitones = min(12, max(-12, pitchSemitones))
        self.gainDb = min(12, max(-12, gainDb))
        self.eqLowDb = min(12, max(-12, eqLowDb))
        self.eqMidDb = min(12, max(-12, eqMidDb))
        self.eqHighDb = min(12, max(-12, eqHighDb))
        self.compressionRatio = min(20, max(1, compressionRatio))
        self.reverbMix = min(1, max(0, reverbMix))
        self.normalizationEnabled = normalizationEnabled
        self.radioStyle = radioStyle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            pitchSemitones: try c.decodeIfPresent(Double.self, forKey: .pitchSemitones) ?? 0,
            gainDb: try c.decodeIfPresent(Double.self, forKey: .gainDb) ?? 0,
            eqLowDb: try c.decodeIfPresent(Double.self, forKey: .eqLowDb) ?? 0,
            eqMidDb: try c.decodeIfPresent(Double.self, forKey: .eqMidDb) ?? 0,
            eqHighDb: try c.decodeIfPresent(Double.self, forKey: .eqHighDb) ?? 0,
            compressionRatio: try c.decodeIfPresent(Double.self, forKey: .compressionRatio) ?? 2,
            reverbMix: try c.decodeIfPresent(Double.self, forKey: .reverbMix) ?? 0,
            normalizationEnabled: try c.decodeIfPresent(Bool.self, forKey: .normalizationEnabled) ?? true,
            radioStyle: try c.decodeIfPresent(Bool.self, forKey: .radioStyle) ?? false
        )
    }

    /// Deterministic fingerprint of the processing values, used as part of
    /// the synthesis request's cache key. Two configs with the same values
    /// produce the same fingerprint.
    public func fingerprint() -> String {
        let parts = [
            "pitch", DJVoiceProfile.formatted(pitchSemitones),
            "gain", DJVoiceProfile.formatted(gainDb),
            "eqLow", DJVoiceProfile.formatted(eqLowDb),
            "eqMid", DJVoiceProfile.formatted(eqMidDb),
            "eqHigh", DJVoiceProfile.formatted(eqHighDb),
            "comp", DJVoiceProfile.formatted(compressionRatio),
            "reverb", DJVoiceProfile.formatted(reverbMix),
            "norm", normalizationEnabled ? "1" : "0",
            "radio", radioStyle ? "1" : "0",
        ]
        return parts.joined(separator: ":")
    }
}

// MARK: - Commentary

public enum DJCommentaryFrequency: String, Codable, CaseIterable, Sendable {
    case off, minimal, balanced, frequent, adaptive

    public var title: String {
        switch self {
        case .off: return "Off"
        case .minimal: return "Minimal"
        case .balanced: return "Balanced"
        case .frequent: return "Frequent"
        case .adaptive: return "Adaptive"
        }
    }

    /// One step towards silence. `.off` stays `.off`.
    public func steppedDown() -> DJCommentaryFrequency {
        switch self {
        case .off: return .off
        case .minimal: return .off
        case .balanced: return .minimal
        case .frequent: return .balanced
        case .adaptive: return .balanced
        }
    }

    /// One step towards more commentary. `.frequent` stays `.frequent`.
    public func steppedUp() -> DJCommentaryFrequency {
        switch self {
        case .off: return .minimal
        case .minimal: return .balanced
        case .balanced: return .frequent
        case .frequent: return .frequent
        case .adaptive: return .frequent
        }
    }
}

public enum DJCommentaryLength: String, Codable, CaseIterable, Sendable {
    case brief, standard, detailed, adaptive

    public var title: String {
        switch self {
        case .brief: return "Brief"
        case .standard: return "Standard"
        case .detailed: return "Detailed"
        case .adaptive: return "Adaptive"
        }
    }

    /// One step shorter. `.brief` stays `.brief`; `.adaptive` resolves to
    /// `.standard` before stepping.
    public func steppedDown() -> DJCommentaryLength {
        switch self {
        case .brief: return .brief
        case .standard: return .brief
        case .detailed: return .standard
        case .adaptive: return .brief
        }
    }

    /// One step longer. `.detailed` stays `.detailed`; `.adaptive`
    /// resolves to `.standard` before stepping.
    public func steppedUp() -> DJCommentaryLength {
        switch self {
        case .brief: return .standard
        case .standard: return .detailed
        case .detailed: return .detailed
        case .adaptive: return .detailed
        }
    }
}

public enum DJCommentaryCategory: String, Codable, CaseIterable, Sendable {
    case sessionGreeting, songIntro, artistIntro, albumIntro, discovery, forgottenFavorite, listeningStats, recommendationReason, genreTransition, moodTransition, milestone, sessionSummary, timeOfDay, newMusic, listeningInsight

    public var title: String {
        switch self {
        case .sessionGreeting: return "Session greeting"
        case .songIntro: return "Song introductions"
        case .artistIntro: return "Artist introductions"
        case .albumIntro: return "Album introductions"
        case .discovery: return "Discoveries"
        case .forgottenFavorite: return "Forgotten favorites"
        case .listeningStats: return "Listening stats"
        case .recommendationReason: return "Why this song"
        case .genreTransition: return "Genre changes"
        case .moodTransition: return "Mood changes"
        case .milestone: return "Milestones"
        case .sessionSummary: return "Session summary"
        case .timeOfDay: return "Time of day"
        case .newMusic: return "New music"
        case .listeningInsight: return "Listening insights"
        }
    }
}

// MARK: - Profile

public struct DJVoiceProfile: Codable, Equatable, Sendable, Identifiable {
    public static let maxCustomInstructionsLength = 1_000
    public static let defaultVoiceId = DJVoiceCatalog.defaultVoiceId

    public var id: UUID
    public var name: String
    public var voiceId: String
    public var engine: DJVoiceEngineKind
    public var language: String
    public var personality: DJPersonality
    /// Free-form style guidance from the listener, at most 1,000
    /// characters. It steers phrasing only — it is never spoken aloud and
    /// never overrides safety or factuality rules.
    public var customInstructions: String
    public var speechRate: Double
    public var processingPreset: DJVoiceProcessingPreset
    public var processing: DJVoiceProcessingConfig
    public var voiceVolume: Double
    public var ducking: Double
    public var duckFadeIn: Double
    public var restoreDuration: Double
    public var commentaryFrequency: DJCommentaryFrequency
    public var commentaryLength: DJCommentaryLength
    public var enabledCategories: Set<DJCommentaryCategory>
    public var speakBeforeSongs: Bool
    public var speakBetweenSongs: Bool
    public var speakOverIntros: Bool
    public var sessionGreeting: Bool
    public var sessionSummary: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        voiceId: String = DJVoiceCatalog.defaultVoiceId,
        engine: DJVoiceEngineKind = .kokoroMLX,
        // Accepted for source compatibility with memberwise construction.
        // It is never stored as given: the profile language always follows
        // its voice, so profile language and voice language can never
        // disagree.
        language: String? = nil,
        personality: DJPersonality = .natural,
        customInstructions: String = "",
        speechRate: Double = 1.0,
        processingPreset: DJVoiceProcessingPreset = .natural,
        processing: DJVoiceProcessingConfig? = nil,
        voiceVolume: Double = 0.9,
        ducking: Double = 0.5,
        duckFadeIn: Double = 0.5,
        restoreDuration: Double = 1.0,
        commentaryFrequency: DJCommentaryFrequency = .balanced,
        commentaryLength: DJCommentaryLength = .standard,
        enabledCategories: Set<DJCommentaryCategory>? = nil,
        speakBeforeSongs: Bool = true,
        speakBetweenSongs: Bool = true,
        speakOverIntros: Bool = false,
        sessionGreeting: Bool = true,
        sessionSummary: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Unknown voice ids fall back to the default voice; the profile
        // language always follows its voice so the two can never disagree.
        let resolvedVoiceId = DJVoiceCatalog.contains(id: voiceId) ? voiceId : DJVoiceCatalog.defaultVoiceId
        self.voiceId = resolvedVoiceId
        self.engine = engine
        // The language is derived from the voice, never set independently,
        // so profile language and voice language can never disagree.
        self.language = DJVoiceCatalog.language(forVoiceId: resolvedVoiceId) ?? "en-US"
        self.personality = personality
        self.customInstructions = Self.clampedInstructions(customInstructions)
        self.speechRate = min(2.0, max(0.5, speechRate))
        self.processingPreset = processingPreset
        self.processing = processing ?? processingPreset.config() ?? .default
        self.voiceVolume = min(1, max(0, voiceVolume))
        self.ducking = min(1, max(0, ducking))
        self.duckFadeIn = min(3.0, max(0.1, duckFadeIn))
        self.restoreDuration = min(5.0, max(0.5, restoreDuration))
        self.commentaryFrequency = commentaryFrequency
        self.commentaryLength = commentaryLength
        self.enabledCategories = enabledCategories ?? Set(DJCommentaryCategory.allCases)
        self.speakBeforeSongs = speakBeforeSongs
        self.speakBetweenSongs = speakBetweenSongs
        self.speakOverIntros = speakOverIntros
        self.sessionGreeting = sessionGreeting
        self.sessionSummary = sessionSummary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The profile a fresh install starts with.
    public static var `default`: DJVoiceProfile { builtInPresets[0] }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Enums are decoded from their raw string so an unknown raw value
        // from a newer version falls back to the default instead of
        // failing the whole profile.
        let engineRaw = try c.decodeIfPresent(String.self, forKey: .engine)
        let personalityRaw = try c.decodeIfPresent(String.self, forKey: .personality)
        let presetRaw = try c.decodeIfPresent(String.self, forKey: .processingPreset)
        let frequencyRaw = try c.decodeIfPresent(String.self, forKey: .commentaryFrequency)
        let lengthRaw = try c.decodeIfPresent(String.self, forKey: .commentaryLength)
        let categoriesRaw = try c.decodeIfPresent(Set<String>.self, forKey: .enabledCategories)
        let voiceId = try c.decodeIfPresent(String.self, forKey: .voiceId) ?? DJVoiceCatalog.defaultVoiceId
        let resolvedVoiceId = DJVoiceCatalog.contains(id: voiceId) ? voiceId : DJVoiceCatalog.defaultVoiceId
        let preset = DJVoiceProcessingPreset(rawValue: presetRaw ?? "") ?? .natural
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            name: try c.decodeIfPresent(String.self, forKey: .name) ?? "DJ Voice",
            voiceId: resolvedVoiceId,
            engine: DJVoiceEngineKind(rawValue: engineRaw ?? "") ?? .kokoroMLX,
            personality: DJPersonality(rawValue: personalityRaw ?? "") ?? .natural,
            customInstructions: try c.decodeIfPresent(String.self, forKey: .customInstructions) ?? "",
            speechRate: try c.decodeIfPresent(Double.self, forKey: .speechRate) ?? 1.0,
            processingPreset: preset,
            processing: try c.decodeIfPresent(DJVoiceProcessingConfig.self, forKey: .processing),
            voiceVolume: try c.decodeIfPresent(Double.self, forKey: .voiceVolume) ?? 0.9,
            ducking: try c.decodeIfPresent(Double.self, forKey: .ducking) ?? 0.5,
            duckFadeIn: try c.decodeIfPresent(Double.self, forKey: .duckFadeIn) ?? 0.5,
            restoreDuration: try c.decodeIfPresent(Double.self, forKey: .restoreDuration) ?? 1.0,
            commentaryFrequency: DJCommentaryFrequency(rawValue: frequencyRaw ?? "") ?? .balanced,
            commentaryLength: DJCommentaryLength(rawValue: lengthRaw ?? "") ?? .standard,
            enabledCategories: categoriesRaw.map { Set($0.compactMap(DJCommentaryCategory.init(rawValue:))) },
            speakBeforeSongs: try c.decodeIfPresent(Bool.self, forKey: .speakBeforeSongs) ?? true,
            speakBetweenSongs: try c.decodeIfPresent(Bool.self, forKey: .speakBetweenSongs) ?? true,
            speakOverIntros: try c.decodeIfPresent(Bool.self, forKey: .speakOverIntros) ?? false,
            sessionGreeting: try c.decodeIfPresent(Bool.self, forKey: .sessionGreeting) ?? true,
            sessionSummary: try c.decodeIfPresent(Bool.self, forKey: .sessionSummary) ?? true,
            createdAt: try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(),
            updatedAt: try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        )
    }

    static func clampedInstructions(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxCustomInstructionsLength else { return trimmed }
        return String(trimmed.prefix(maxCustomInstructionsLength))
    }

    /// Stable two-decimal formatting for fingerprints. Locale-independent
    /// so the same values always produce the same fingerprint.
    static func formatted(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    // MARK: - Built-in presets

    /// The eight built-in presets. Each has a fixed id so the active
    /// profile reference survives across launches, and genuinely distinct
    /// values: a different voice, personality, speech rate, frequency,
    /// length, processing preset, volume/ducking and category set.
    public static let builtInPresets: [DJVoiceProfile] = [
        DJVoiceProfile(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000001") ?? UUID(),
            name: "OpenTune Default",
            voiceId: "af_heart",
            personality: .natural,
            speechRate: 1.0,
            processingPreset: .natural,
            voiceVolume: 0.9, ducking: 0.5, duckFadeIn: 0.5, restoreDuration: 1.0,
            commentaryFrequency: .balanced, commentaryLength: .standard,
            enabledCategories: Set(DJCommentaryCategory.allCases),
            speakBeforeSongs: true, speakBetweenSongs: true, speakOverIntros: false,
            sessionGreeting: true, sessionSummary: true
        ),
        DJVoiceProfile(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000002") ?? UUID(),
            name: "Morning DJ",
            voiceId: "af_bella",
            personality: .energetic,
            speechRate: 1.05,
            processingPreset: .bright,
            voiceVolume: 0.9, ducking: 0.45, duckFadeIn: 0.4, restoreDuration: 0.8,
            commentaryFrequency: .frequent, commentaryLength: .brief,
            enabledCategories: [.sessionGreeting, .songIntro, .timeOfDay, .moodTransition, .newMusic, .recommendationReason],
            speakBeforeSongs: true, speakBetweenSongs: true, speakOverIntros: false,
            sessionGreeting: true, sessionSummary: true
        ),
        DJVoiceProfile(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000003") ?? UUID(),
            name: "Late Night DJ",
            voiceId: "am_onyx",
            personality: .lateNight,
            speechRate: 0.92,
            processingPreset: .lateNight,
            voiceVolume: 0.8, ducking: 0.6, duckFadeIn: 0.8, restoreDuration: 1.5,
            commentaryFrequency: .minimal, commentaryLength: .brief,
            enabledCategories: [.sessionGreeting, .songIntro, .timeOfDay, .moodTransition, .forgottenFavorite],
            speakBeforeSongs: true, speakBetweenSongs: false, speakOverIntros: false,
            sessionGreeting: true, sessionSummary: false
        ),
        DJVoiceProfile(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000004") ?? UUID(),
            name: "Energetic DJ",
            voiceId: "af_nicole",
            personality: .enthusiastic,
            speechRate: 1.12,
            processingPreset: .broadcast,
            voiceVolume: 0.95, ducking: 0.4, duckFadeIn: 0.35, restoreDuration: 0.7,
            commentaryFrequency: .frequent, commentaryLength: .standard,
            enabledCategories: [.sessionGreeting, .songIntro, .moodTransition, .genreTransition, .milestone, .newMusic, .recommendationReason],
            speakBeforeSongs: true, speakBetweenSongs: true, speakOverIntros: true,
            sessionGreeting: true, sessionSummary: true
        ),
        DJVoiceProfile(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000005") ?? UUID(),
            name: "Discovery DJ",
            voiceId: "am_fenrir",
            personality: .discovery,
            speechRate: 1.0,
            processingPreset: .clear,
            voiceVolume: 0.9, ducking: 0.5, duckFadeIn: 0.5, restoreDuration: 1.0,
            commentaryFrequency: .balanced, commentaryLength: .detailed,
            enabledCategories: [.sessionGreeting, .songIntro, .artistIntro, .albumIntro, .discovery, .newMusic, .listeningInsight, .recommendationReason],
            speakBeforeSongs: true, speakBetweenSongs: true, speakOverIntros: false,
            sessionGreeting: true, sessionSummary: true
        ),
        DJVoiceProfile(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000006") ?? UUID(),
            name: "Minimal DJ",
            voiceId: "bm_george",
            personality: .minimal,
            speechRate: 0.98,
            processingPreset: .soft,
            voiceVolume: 0.85, ducking: 0.55, duckFadeIn: 0.6, restoreDuration: 1.2,
            commentaryFrequency: .minimal, commentaryLength: .brief,
            enabledCategories: [.songIntro, .recommendationReason],
            speakBeforeSongs: true, speakBetweenSongs: false, speakOverIntros: false,
            sessionGreeting: false, sessionSummary: false
        ),
        DJVoiceProfile(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000007") ?? UUID(),
            name: "Radio Host",
            voiceId: "am_michael",
            personality: .radioHost,
            speechRate: 1.0,
            processingPreset: .radio,
            voiceVolume: 0.95, ducking: 0.35, duckFadeIn: 0.3, restoreDuration: 0.6,
            commentaryFrequency: .frequent, commentaryLength: .detailed,
            enabledCategories: [.sessionGreeting, .songIntro, .artistIntro, .albumIntro, .genreTransition, .moodTransition, .timeOfDay, .milestone, .sessionSummary, .listeningStats],
            speakBeforeSongs: true, speakBetweenSongs: true, speakOverIntros: true,
            sessionGreeting: true, sessionSummary: true
        ),
        DJVoiceProfile(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000008") ?? UUID(),
            name: "Focus DJ",
            voiceId: "bf_lily",
            personality: .professional,
            speechRate: 0.95,
            processingPreset: .studio,
            voiceVolume: 0.75, ducking: 0.7, duckFadeIn: 0.9, restoreDuration: 2.0,
            commentaryFrequency: .minimal, commentaryLength: .brief,
            enabledCategories: [.songIntro, .sessionSummary],
            speakBeforeSongs: false, speakBetweenSongs: false, speakOverIntros: false,
            sessionGreeting: false, sessionSummary: true
        ),
    ]
}
