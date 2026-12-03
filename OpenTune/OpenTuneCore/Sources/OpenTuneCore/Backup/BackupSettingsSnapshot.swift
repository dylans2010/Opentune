import Foundation

/// The app layer's allowlisted settings snapshot for a backup.
///
/// Plain `Codable` data only. The engine never reads `UserDefaults` directly
/// (OpenTuneCore is Foundation-only and has no app-layer access): the app
/// layer fills this struct from its explicit settings allowlist and hands it
/// to the backup writer.
///
/// Deliberately secret-free: the settings audit found zero Keychain usage in
/// the repo, and this struct has no secret fields by construction — no API
/// keys, tokens, passwords or sync credentials may ever be added here.
///
/// Decoding rules (additive, per repo convention):
/// - every field is optional and decoded with `decodeIfPresent`, so a missing
///   key simply means "not set on the source device";
/// - enum raw values are validated against the known cases — an unknown raw
///   value decodes to `nil` instead of failing the whole snapshot;
/// - numerics are clamped into their live ranges (`player.speed` 0.5–2.0,
///   `sing.vocalLevel` 0–1, etc.);
/// - the three blob values (`player.audioEffects`, `player.transitionProfile`,
///   `player.loudness`) are stored as decoded JSON objects of their Codable
///   structs, never as base64; a corrupt blob decodes to `nil` rather than
///   failing the snapshot;
/// - the two fields whose type changed after the engine slice
///   (`playback.background` was `Bool`, `lyrics.fontSize` and
///   `haptics.audioReactiveStrength` were numbers) decode tolerantly: a
///   value of the old type is dropped to `nil` instead of failing the group
///   that contains it, so a backup written by the unshipped engine schema
///   still restores everything else.
///
/// Excluded by the settings audit and therefore absent here:
/// `statistics.liveTrackingStartedAt`, `opentune.widget.snapshot.v1/v2`,
/// `transfer.onboardingShown`, `player.transitionAutomaticDefaultApplied`,
/// legacy `player.eq*` keys, Open Share sync links/history, and audio-profile
/// route assignments (hardware-specific).
public struct BackupSettingsSnapshot: Codable, Hashable, Sendable {

    // MARK: - Groups

    public struct General: Codable, Hashable, Sendable {
        /// `general.language`.
        public var language: String?
        /// `general.region`.
        public var region: String?
        /// `general.startupTab`.
        public var startupTab: String?
        /// `general.restoreSession`.
        public var restoreSession: Bool?

        public init(language: String? = nil, region: String? = nil, startupTab: String? = nil, restoreSession: Bool? = nil) {
            self.language = language
            self.region = region
            self.startupTab = startupTab
            self.restoreSession = restoreSession
        }

        private enum CodingKeys: String, CodingKey { case language, region, startupTab, restoreSession }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                language: try c.decodeIfPresent(String.self, forKey: .language),
                region: try c.decodeIfPresent(String.self, forKey: .region),
                startupTab: try c.decodeIfPresent(String.self, forKey: .startupTab),
                restoreSession: try c.decodeIfPresent(Bool.self, forKey: .restoreSession)
            )
        }
    }

    public struct Playback: Codable, Hashable, Sendable {
        public static let speedRange: ClosedRange<Double> = 0.5 ... 2.0
        public static let stereoBalanceRange: ClosedRange<Double> = -1 ... 1
        public static let sleepFadeRange: ClosedRange<Double> = 0 ... 60

        /// `player.speed`, clamped to 0.5–2.0.
        public var speed: Double?
        /// `player.keepPitch`.
        public var keepPitch: Bool?
        /// `player.autoplay`.
        public var autoplay: Bool?
        /// `player.gapless`.
        public var gapless: Bool?
        /// `player.monoAudio`.
        public var monoAudio: Bool?
        /// `player.stereoBalance`, clamped to -1...1.
        public var stereoBalance: Double?
        /// `player.repeat` — validated against `RepeatMode` raw values.
        public var repeatMode: RepeatMode?
        /// `player.shuffleMode` — validated against `ShuffleMode` raw values.
        public var shuffleMode: ShuffleMode?
        /// `player.shuffleIncludeRecommendations`.
        public var shuffleIncludeRecommendations: Bool?
        /// `player.cellularQuality` (stored verbatim; quality labels are free-form).
        public var cellularQuality: String?
        /// `player.wifiOnlyQuality` (stored verbatim).
        public var wifiOnlyQuality: String?
        /// `player.defaultSleepMinutes`.
        public var defaultSleepMinutes: Int?
        /// `player.sleepFadeSeconds`, clamped to 0...60.
        public var sleepFadeSeconds: Double?
        /// `player.lyricsPreview`.
        public var lyricsPreview: Bool?
        /// `player.animatedBackground`.
        public var animatedBackground: Bool?
        /// `player.background` — the background mode, e.g. `"artwork"`.
        /// A `String`: the engine slice mistyped this as `Bool`.
        public var background: String?
        /// `player.effectsBypassed`.
        public var effectsBypassed: Bool?

        public init(
            speed: Double? = nil,
            keepPitch: Bool? = nil,
            autoplay: Bool? = nil,
            gapless: Bool? = nil,
            monoAudio: Bool? = nil,
            stereoBalance: Double? = nil,
            repeatMode: RepeatMode? = nil,
            shuffleMode: ShuffleMode? = nil,
            shuffleIncludeRecommendations: Bool? = nil,
            cellularQuality: String? = nil,
            wifiOnlyQuality: String? = nil,
            defaultSleepMinutes: Int? = nil,
            sleepFadeSeconds: Double? = nil,
            lyricsPreview: Bool? = nil,
            animatedBackground: Bool? = nil,
            background: String? = nil,
            effectsBypassed: Bool? = nil
        ) {
            self.speed = speed.map { BackupValueClamping.clamp($0, to: Self.speedRange) }
            self.keepPitch = keepPitch
            self.autoplay = autoplay
            self.gapless = gapless
            self.monoAudio = monoAudio
            self.stereoBalance = stereoBalance.map { BackupValueClamping.clamp($0, to: Self.stereoBalanceRange) }
            self.repeatMode = repeatMode
            self.shuffleMode = shuffleMode
            self.shuffleIncludeRecommendations = shuffleIncludeRecommendations
            self.cellularQuality = cellularQuality
            self.wifiOnlyQuality = wifiOnlyQuality
            self.defaultSleepMinutes = defaultSleepMinutes.map { max(0, $0) }
            self.sleepFadeSeconds = sleepFadeSeconds.map { BackupValueClamping.clamp($0, to: Self.sleepFadeRange) }
            self.lyricsPreview = lyricsPreview
            self.animatedBackground = animatedBackground
            self.background = background.flatMap { $0.isEmpty ? nil : $0 }
            self.effectsBypassed = effectsBypassed
        }

        private enum CodingKeys: String, CodingKey {
            case speed, keepPitch, autoplay, gapless, monoAudio, stereoBalance
            case repeatMode, shuffleMode, shuffleIncludeRecommendations
            case cellularQuality, wifiOnlyQuality, defaultSleepMinutes, sleepFadeSeconds
            case lyricsPreview, animatedBackground, background, effectsBypassed
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                speed: try c.decodeIfPresent(Double.self, forKey: .speed),
                keepPitch: try c.decodeIfPresent(Bool.self, forKey: .keepPitch),
                autoplay: try c.decodeIfPresent(Bool.self, forKey: .autoplay),
                gapless: try c.decodeIfPresent(Bool.self, forKey: .gapless),
                monoAudio: try c.decodeIfPresent(Bool.self, forKey: .monoAudio),
                stereoBalance: try c.decodeIfPresent(Double.self, forKey: .stereoBalance),
                repeatMode: try? c.decode(RepeatMode.self, forKey: .repeatMode),
                shuffleMode: try? c.decode(ShuffleMode.self, forKey: .shuffleMode),
                shuffleIncludeRecommendations: try c.decodeIfPresent(Bool.self, forKey: .shuffleIncludeRecommendations),
                cellularQuality: try c.decodeIfPresent(String.self, forKey: .cellularQuality),
                wifiOnlyQuality: try c.decodeIfPresent(String.self, forKey: .wifiOnlyQuality),
                defaultSleepMinutes: try c.decodeIfPresent(Int.self, forKey: .defaultSleepMinutes),
                sleepFadeSeconds: try c.decodeIfPresent(Double.self, forKey: .sleepFadeSeconds),
                lyricsPreview: try c.decodeIfPresent(Bool.self, forKey: .lyricsPreview),
                animatedBackground: try c.decodeIfPresent(Bool.self, forKey: .animatedBackground),
                // Tolerates the old `Bool` shape: a non-String value drops
                // to `nil` instead of failing the whole playback group.
                background: try? c.decode(String.self, forKey: .background),
                effectsBypassed: try c.decodeIfPresent(Bool.self, forKey: .effectsBypassed)
            )
        }
    }

    /// The three blob settings, stored as decoded JSON objects — never base64.
    /// A blob that fails to decode is dropped (`nil`) instead of failing the
    /// snapshot. Route assignments from `AudioProfiles` are excluded:
    /// they are hardware-specific and must never cross devices.
    public struct AudioBlobs: Codable, Hashable, Sendable {
        /// `player.audioEffects` (`AudioEffectsProfile`).
        public var audioEffects: AudioEffectsProfile?
        /// `player.transitionProfile` (`TransitionProfile`).
        public var transitionProfile: TransitionProfile?
        /// `player.loudness` (`LoudnessSettings`).
        public var loudness: LoudnessSettings?
        /// `player.loudnessNormalization`.
        public var loudnessNormalization: Bool?

        public init(
            audioEffects: AudioEffectsProfile? = nil,
            transitionProfile: TransitionProfile? = nil,
            loudness: LoudnessSettings? = nil,
            loudnessNormalization: Bool? = nil
        ) {
            self.audioEffects = audioEffects
            self.transitionProfile = transitionProfile
            self.loudness = loudness
            self.loudnessNormalization = loudnessNormalization
        }

        private enum CodingKeys: String, CodingKey {
            case audioEffects, transitionProfile, loudness, loudnessNormalization
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                audioEffects: try? c.decode(AudioEffectsProfile.self, forKey: .audioEffects),
                transitionProfile: try? c.decode(TransitionProfile.self, forKey: .transitionProfile),
                loudness: try? c.decode(LoudnessSettings.self, forKey: .loudness),
                loudnessNormalization: try c.decodeIfPresent(Bool.self, forKey: .loudnessNormalization)
            )
        }
    }

    public struct Appearance: Codable, Hashable, Sendable {
        /// Valid `appearance.colorScheme` raw values.
        public static let colorSchemes: Set<String> = ["system", "light", "dark"]

        /// `appearance.colorScheme` — validated; unknown values decode to `nil`.
        public var colorScheme: String?
        /// `appearance.accentPreset`.
        public var accentPreset: String?
        /// `appearance.artworkColors`.
        public var artworkColors: Bool?
        /// `appearance.font`.
        public var font: String?
        /// `appearance.weight`.
        public var weight: String?
        /// `appearance.hapticsEnabled`.
        public var hapticsEnabled: Bool?
        /// Motion-artwork preference raw value (see `MotionArtworkPreference`).
        public var motionArtwork: String?

        public init(
            colorScheme: String? = nil,
            accentPreset: String? = nil,
            artworkColors: Bool? = nil,
            font: String? = nil,
            weight: String? = nil,
            hapticsEnabled: Bool? = nil,
            motionArtwork: String? = nil
        ) {
            self.colorScheme = colorScheme.flatMap { Self.colorSchemes.contains($0) ? $0 : nil }
            self.accentPreset = accentPreset
            self.artworkColors = artworkColors
            self.font = font
            self.weight = weight
            self.hapticsEnabled = hapticsEnabled
            self.motionArtwork = motionArtwork
        }

        private enum CodingKeys: String, CodingKey {
            case colorScheme, accentPreset, artworkColors, font, weight, hapticsEnabled, motionArtwork
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                colorScheme: try c.decodeIfPresent(String.self, forKey: .colorScheme),
                accentPreset: try c.decodeIfPresent(String.self, forKey: .accentPreset),
                artworkColors: try c.decodeIfPresent(Bool.self, forKey: .artworkColors),
                font: try c.decodeIfPresent(String.self, forKey: .font),
                weight: try c.decodeIfPresent(String.self, forKey: .weight),
                hapticsEnabled: try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled),
                motionArtwork: try c.decodeIfPresent(String.self, forKey: .motionArtwork)
            )
        }
    }

    public struct Downloads: Codable, Hashable, Sendable {
        /// `downloads.wifiOnly`.
        public var wifiOnly: Bool?

        public init(wifiOnly: Bool? = nil) { self.wifiOnly = wifiOnly }
    }

    public struct Sing: Codable, Hashable, Sendable {
        public static let vocalLevelRange: ClosedRange<Double> = 0 ... 1

        /// `sing.vocalLevel`, clamped to 0–1.
        public var vocalLevel: Double?

        public init(vocalLevel: Double? = nil) {
            self.vocalLevel = vocalLevel.map { BackupValueClamping.clamp($0, to: Self.vocalLevelRange) }
        }

        private enum CodingKeys: String, CodingKey { case vocalLevel }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(vocalLevel: try c.decodeIfPresent(Double.self, forKey: .vocalLevel))
        }
    }

    public struct Lyrics: Codable, Hashable, Sendable {
        /// Valid `lyrics.fontSize` raw values (`LyricsFontSize`).
        public static let fontSizes: Set<String> = ["small", "medium", "large"]

        /// `lyrics.fontSize` — a `String` enum raw value (`"small"` /
        /// `"medium"` / `"large"`), validated; unknown values decode to
        /// `nil`. The engine slice mistyped this as a `Double`.
        public var fontSize: String?
        /// `lyrics-translate-with` engine choice (stored verbatim). Kept
        /// for backups that used it; the app now reads/writes
        /// `translationEngine` below.
        public var translateWith: String?
        /// Whether lyrics translation runs automatically.
        public var translationAutomatic: Bool?
        /// Lyrics translation mode raw value (`LyricsTranslationMode`).
        public var translationMode: String?
        /// Preferred lyrics translation target language.
        public var translationTargetLanguage: String?
        /// Lyrics translation engine raw value (`LyricsTranslationEngine`).
        public var translationEngine: String?

        public init(
            fontSize: String? = nil,
            translateWith: String? = nil,
            translationAutomatic: Bool? = nil,
            translationMode: String? = nil,
            translationTargetLanguage: String? = nil,
            translationEngine: String? = nil
        ) {
            self.fontSize = fontSize.flatMap { Self.fontSizes.contains($0) ? $0 : nil }
            self.translateWith = translateWith
            self.translationAutomatic = translationAutomatic
            self.translationMode = translationMode
            self.translationTargetLanguage = translationTargetLanguage
            self.translationEngine = translationEngine
        }

        private enum CodingKeys: String, CodingKey {
            case fontSize, translateWith, translationAutomatic, translationMode
            case translationTargetLanguage, translationEngine
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                // Tolerates the old `Double` shape: a non-String value
                // drops to `nil` instead of failing the whole lyrics group.
                fontSize: try? c.decode(String.self, forKey: .fontSize),
                translateWith: try c.decodeIfPresent(String.self, forKey: .translateWith),
                translationAutomatic: try c.decodeIfPresent(Bool.self, forKey: .translationAutomatic),
                translationMode: try c.decodeIfPresent(String.self, forKey: .translationMode),
                translationTargetLanguage: try c.decodeIfPresent(String.self, forKey: .translationTargetLanguage),
                translationEngine: try c.decodeIfPresent(String.self, forKey: .translationEngine)
            )
        }
    }

    public struct Library: Codable, Hashable, Sendable {
        /// `library.layoutGrid`.
        public var layoutGrid: Bool?
        /// `library.tab`.
        public var tab: String?
        /// `library.sortField`.
        public var sortField: String?
        /// `library.sortAscending`.
        public var sortAscending: Bool?
        /// `discovery.personalizationEnabled`.
        public var personalizationEnabled: Bool?

        public init(
            layoutGrid: Bool? = nil,
            tab: String? = nil,
            sortField: String? = nil,
            sortAscending: Bool? = nil,
            personalizationEnabled: Bool? = nil
        ) {
            self.layoutGrid = layoutGrid
            self.tab = tab
            self.sortField = sortField
            self.sortAscending = sortAscending
            self.personalizationEnabled = personalizationEnabled
        }

        private enum CodingKeys: String, CodingKey {
            case layoutGrid, tab, sortField, sortAscending, personalizationEnabled
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                layoutGrid: try c.decodeIfPresent(Bool.self, forKey: .layoutGrid),
                tab: try c.decodeIfPresent(String.self, forKey: .tab),
                sortField: try c.decodeIfPresent(String.self, forKey: .sortField),
                sortAscending: try c.decodeIfPresent(Bool.self, forKey: .sortAscending),
                personalizationEnabled: try c.decodeIfPresent(Bool.self, forKey: .personalizationEnabled)
            )
        }
    }

    public struct Haptics: Codable, Hashable, Sendable {
        /// Valid `haptics.audioReactive.strength` raw values
        /// (`MusicHapticsStrength`).
        public static let strengths: Set<String> = ["light", "medium", "strong"]

        /// `haptics.music.enabled`.
        public var musicEnabled: Bool?
        /// `haptics.audioReactive.enabled`.
        public var audioReactiveEnabled: Bool?
        /// `haptics.audioReactive.streamedSongs`.
        public var audioReactiveStreamedSongs: Bool?
        /// `haptics.audioReactive.strength` — a `String` enum raw value
        /// (`"light"` / `"medium"` / `"strong"`), validated; unknown values
        /// decode to `nil`. The engine slice mistyped this as a `Double`,
        /// but the stored value is the strength's raw value.
        public var audioReactiveStrength: String?

        public init(
            musicEnabled: Bool? = nil,
            audioReactiveEnabled: Bool? = nil,
            audioReactiveStreamedSongs: Bool? = nil,
            audioReactiveStrength: String? = nil
        ) {
            self.musicEnabled = musicEnabled
            self.audioReactiveEnabled = audioReactiveEnabled
            self.audioReactiveStreamedSongs = audioReactiveStreamedSongs
            self.audioReactiveStrength = audioReactiveStrength.flatMap { Self.strengths.contains($0) ? $0 : nil }
        }

        private enum CodingKeys: String, CodingKey {
            case musicEnabled, audioReactiveEnabled, audioReactiveStreamedSongs, audioReactiveStrength
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                musicEnabled: try c.decodeIfPresent(Bool.self, forKey: .musicEnabled),
                audioReactiveEnabled: try c.decodeIfPresent(Bool.self, forKey: .audioReactiveEnabled),
                audioReactiveStreamedSongs: try c.decodeIfPresent(Bool.self, forKey: .audioReactiveStreamedSongs),
                // Tolerates the old `Double` shape: a non-String value
                // drops to `nil` instead of failing the whole haptics group.
                audioReactiveStrength: try? c.decode(String.self, forKey: .audioReactiveStrength)
            )
        }
    }

    public struct Privacy: Codable, Hashable, Sendable {
        /// Whether listening history is recorded (`Library.recordHistoryKey`).
        public var recordHistory: Bool?

        public init(recordHistory: Bool? = nil) { self.recordHistory = recordHistory }
    }

    public struct DJ: Codable, Hashable, Sendable {
        /// Whether DJ sessions show explanations (`DJSession.explanationsKey`).
        public var showExplanations: Bool?
        /// Global "Use Voice Model for DJ" switch (`djvoice.useVoiceModel`).
        /// The toggle itself is owned by the voice manager; this snapshot
        /// only carries its value. Absent when the model was never enabled.
        public var useVoiceModel: Bool?
        /// The listener's DJ voice profiles (the `DJVoice/profiles.json`
        /// document). Listening history, cached commentary, credentials
        /// and model weights are never backed up — profiles only.
        public var voiceProfiles: [DJVoiceProfile]?
        /// The active DJ voice profile id.
        public var activeVoiceProfileId: UUID?
        /// Favorite voice ids, filtered to voices in the catalog on apply.
        public var favoriteVoiceIds: [String]?

        public init(
            showExplanations: Bool? = nil,
            useVoiceModel: Bool? = nil,
            voiceProfiles: [DJVoiceProfile]? = nil,
            activeVoiceProfileId: UUID? = nil,
            favoriteVoiceIds: [String]? = nil
        ) {
            self.showExplanations = showExplanations
            self.useVoiceModel = useVoiceModel
            self.voiceProfiles = voiceProfiles
            self.activeVoiceProfileId = activeVoiceProfileId
            self.favoriteVoiceIds = favoriteVoiceIds
        }

        private enum CodingKeys: String, CodingKey {
            case showExplanations, useVoiceModel, voiceProfiles, activeVoiceProfileId, favoriteVoiceIds
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                showExplanations: try c.decodeIfPresent(Bool.self, forKey: .showExplanations),
                useVoiceModel: try c.decodeIfPresent(Bool.self, forKey: .useVoiceModel),
                voiceProfiles: try c.decodeIfPresent([DJVoiceProfile].self, forKey: .voiceProfiles),
                activeVoiceProfileId: try c.decodeIfPresent(UUID.self, forKey: .activeVoiceProfileId),
                favoriteVoiceIds: try c.decodeIfPresent([String].self, forKey: .favoriteVoiceIds)
            )
        }
    }

    public struct AudioAnalysis: Codable, Hashable, Sendable {
        /// `audio-analysis.auto`.
        public var auto: Bool?

        public init(auto: Bool? = nil) { self.auto = auto }
    }

    // MARK: - Top level

    public var general: General
    public var playback: Playback
    public var audioBlobs: AudioBlobs
    public var appearance: Appearance
    public var downloads: Downloads
    public var sing: Sing
    public var lyrics: Lyrics
    public var library: Library
    public var haptics: Haptics
    public var privacy: Privacy
    public var dj: DJ
    public var audioAnalysis: AudioAnalysis

    /// Whole `IntelligentDownloads/preferences.json` document.
    public var intelligentDownloads: IntelligentDownloadPreferences?
    /// `MusicMemory/settings.json` — `isEnabled` only; learned preferences
    /// and listening history are never backed up.
    public var musicMemoryEnabled: Bool?
    /// Open Share background-sync flag only (from the SDK sync store's
    /// `links.json`); sync links and history are never backed up.
    public var openShareBackgroundSyncEnabled: Bool?
    /// Named audio profiles only — route assignments are dropped because
    /// they describe this device's hardware.
    public var audioProfiles: [AudioEffectsProfile]?
    /// Transition presets, pair overrides and the automatic preset id.
    public var transitions: TransitionLibrary?
    /// Saved repeat sections, keyed by video id.
    public var sectionRepeat: [String: SavedRepeatSections]?

    public init(
        general: General = General(),
        playback: Playback = Playback(),
        audioBlobs: AudioBlobs = AudioBlobs(),
        appearance: Appearance = Appearance(),
        downloads: Downloads = Downloads(),
        sing: Sing = Sing(),
        lyrics: Lyrics = Lyrics(),
        library: Library = Library(),
        haptics: Haptics = Haptics(),
        privacy: Privacy = Privacy(),
        dj: DJ = DJ(),
        audioAnalysis: AudioAnalysis = AudioAnalysis(),
        intelligentDownloads: IntelligentDownloadPreferences? = nil,
        musicMemoryEnabled: Bool? = nil,
        openShareBackgroundSyncEnabled: Bool? = nil,
        audioProfiles: [AudioEffectsProfile]? = nil,
        transitions: TransitionLibrary? = nil,
        sectionRepeat: [String: SavedRepeatSections]? = nil
    ) {
        self.general = general
        self.playback = playback
        self.audioBlobs = audioBlobs
        self.appearance = appearance
        self.downloads = downloads
        self.sing = sing
        self.lyrics = lyrics
        self.library = library
        self.haptics = haptics
        self.privacy = privacy
        self.dj = dj
        self.audioAnalysis = audioAnalysis
        self.intelligentDownloads = intelligentDownloads
        self.musicMemoryEnabled = musicMemoryEnabled
        self.openShareBackgroundSyncEnabled = openShareBackgroundSyncEnabled
        self.audioProfiles = audioProfiles
        self.transitions = transitions
        self.sectionRepeat = sectionRepeat
    }

    private enum CodingKeys: String, CodingKey {
        case general, playback, audioBlobs, appearance, downloads, sing, lyrics
        case library, haptics, privacy, dj, audioAnalysis, intelligentDownloads
        case musicMemoryEnabled, openShareBackgroundSyncEnabled, audioProfiles
        case transitions, sectionRepeat
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            general: (try? c.decode(General.self, forKey: .general)) ?? General(),
            playback: (try? c.decode(Playback.self, forKey: .playback)) ?? Playback(),
            audioBlobs: (try? c.decode(AudioBlobs.self, forKey: .audioBlobs)) ?? AudioBlobs(),
            appearance: (try? c.decode(Appearance.self, forKey: .appearance)) ?? Appearance(),
            downloads: (try? c.decode(Downloads.self, forKey: .downloads)) ?? Downloads(),
            sing: (try? c.decode(Sing.self, forKey: .sing)) ?? Sing(),
            lyrics: (try? c.decode(Lyrics.self, forKey: .lyrics)) ?? Lyrics(),
            library: (try? c.decode(Library.self, forKey: .library)) ?? Library(),
            haptics: (try? c.decode(Haptics.self, forKey: .haptics)) ?? Haptics(),
            privacy: (try? c.decode(Privacy.self, forKey: .privacy)) ?? Privacy(),
            dj: (try? c.decode(DJ.self, forKey: .dj)) ?? DJ(),
            audioAnalysis: (try? c.decode(AudioAnalysis.self, forKey: .audioAnalysis)) ?? AudioAnalysis(),
            intelligentDownloads: try? c.decode(IntelligentDownloadPreferences.self, forKey: .intelligentDownloads),
            musicMemoryEnabled: try? c.decode(Bool.self, forKey: .musicMemoryEnabled),
            openShareBackgroundSyncEnabled: try? c.decode(Bool.self, forKey: .openShareBackgroundSyncEnabled),
            audioProfiles: try? c.decode([AudioEffectsProfile].self, forKey: .audioProfiles),
            transitions: try? c.decode(TransitionLibrary.self, forKey: .transitions),
            sectionRepeat: try? c.decode([String: SavedRepeatSections].self, forKey: .sectionRepeat)
        )
    }
}

/// Shared numeric clamping for backup decoding. Finite values are clamped
/// into range; non-finite values (NaN/inf) fall back to the range midpoint so
/// a corrupt number can never poison a restore.
enum BackupValueClamping {
    static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return (range.lowerBound + range.upperBound) / 2 }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    static func clamp(_ value: Float, to range: ClosedRange<Float>) -> Float {
        guard value.isFinite else { return (range.lowerBound + range.upperBound) / 2 }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}
