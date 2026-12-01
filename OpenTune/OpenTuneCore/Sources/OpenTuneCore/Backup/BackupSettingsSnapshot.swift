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
///   failing the snapshot.
///
/// Excluded by the settings audit and therefore absent here:
/// `statistics.liveTrackingStartedAt`, `opentune.widget.snapshot.v1/v2`,
/// `transfer.onboardingShown`, `player.transitionAutomaticDefaultApplied`,
/// Open Share sync links/history, and audio-profile route assignments
/// (hardware-specific).
public struct BackupSettingsSnapshot: Codable, Hashable, Sendable {

    // MARK: - Groups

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
        /// `player.background`.
        public var background: Bool?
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
            background: Bool? = nil,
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
            self.background = background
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
                background: try c.decodeIfPresent(Bool.self, forKey: .background),
                effectsBypassed: try c.decodeIfPresent(Bool.self, forKey: .effectsBypassed)
            )
        }
    }

    public struct Equalizer: Codable, Hashable, Sendable {
        public static let gainRange: ClosedRange<Float> = -12 ... 12
        public static let maxBandCount = 32

        /// `player.eqEnabled`.
        public var enabled: Bool?
        /// `player.eqPresetId`.
        public var presetId: String?
        /// `player.eqPreampDb`, clamped to -12...12.
        public var preampDb: Float?
        /// `player.eqBands`, each band clamped to -12...12, capped at 32 bands.
        public var bands: [Float]?

        public init(enabled: Bool? = nil, presetId: String? = nil, preampDb: Float? = nil, bands: [Float]? = nil) {
            self.enabled = enabled
            self.presetId = presetId
            self.preampDb = preampDb.map { BackupValueClamping.clamp($0, to: Self.gainRange) }
            self.bands = bands.map { Array($0.prefix(Self.maxBandCount)).map { BackupValueClamping.clamp($0, to: Self.gainRange) } }
        }

        private enum CodingKeys: String, CodingKey { case enabled, presetId, preampDb, bands }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled),
                presetId: try c.decodeIfPresent(String.self, forKey: .presetId),
                preampDb: try c.decodeIfPresent(Float.self, forKey: .preampDb),
                bands: try c.decodeIfPresent([Float].self, forKey: .bands)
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

        public init(
            colorScheme: String? = nil,
            accentPreset: String? = nil,
            artworkColors: Bool? = nil,
            font: String? = nil,
            weight: String? = nil,
            hapticsEnabled: Bool? = nil
        ) {
            self.colorScheme = colorScheme.flatMap { Self.colorSchemes.contains($0) ? $0 : nil }
            self.accentPreset = accentPreset
            self.artworkColors = artworkColors
            self.font = font
            self.weight = weight
            self.hapticsEnabled = hapticsEnabled
        }

        private enum CodingKeys: String, CodingKey {
            case colorScheme, accentPreset, artworkColors, font, weight, hapticsEnabled
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                colorScheme: try c.decodeIfPresent(String.self, forKey: .colorScheme),
                accentPreset: try c.decodeIfPresent(String.self, forKey: .accentPreset),
                artworkColors: try c.decodeIfPresent(Bool.self, forKey: .artworkColors),
                font: try c.decodeIfPresent(String.self, forKey: .font),
                weight: try c.decodeIfPresent(String.self, forKey: .weight),
                hapticsEnabled: try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled)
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
        public static let fontSizeRange: ClosedRange<Double> = 10 ... 32

        /// `lyrics.fontSize`, clamped to 10...32.
        public var fontSize: Double?
        /// `lyrics-translate-with` engine choice (stored verbatim).
        public var translateWith: String?

        public init(fontSize: Double? = nil, translateWith: String? = nil) {
            self.fontSize = fontSize.map { BackupValueClamping.clamp($0, to: Self.fontSizeRange) }
            self.translateWith = translateWith
        }

        private enum CodingKeys: String, CodingKey { case fontSize, translateWith }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                fontSize: try c.decodeIfPresent(Double.self, forKey: .fontSize),
                translateWith: try c.decodeIfPresent(String.self, forKey: .translateWith)
            )
        }
    }

    public struct Haptics: Codable, Hashable, Sendable {
        public static let strengthRange: ClosedRange<Double> = 0 ... 1

        /// `haptics.music.enabled`.
        public var musicEnabled: Bool?
        /// `haptics.audioReactive.enabled`.
        public var audioReactiveEnabled: Bool?
        /// `haptics.audioReactive.streamedSongs`.
        public var audioReactiveStreamedSongs: Bool?
        /// `haptics.audioReactive.strength`, clamped to 0–1.
        public var audioReactiveStrength: Double?

        public init(
            musicEnabled: Bool? = nil,
            audioReactiveEnabled: Bool? = nil,
            audioReactiveStreamedSongs: Bool? = nil,
            audioReactiveStrength: Double? = nil
        ) {
            self.musicEnabled = musicEnabled
            self.audioReactiveEnabled = audioReactiveEnabled
            self.audioReactiveStreamedSongs = audioReactiveStreamedSongs
            self.audioReactiveStrength = audioReactiveStrength.map { BackupValueClamping.clamp($0, to: Self.strengthRange) }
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
                audioReactiveStrength: try c.decodeIfPresent(Double.self, forKey: .audioReactiveStrength)
            )
        }
    }

    public struct AudioAnalysis: Codable, Hashable, Sendable {
        /// `audio-analysis.auto`.
        public var auto: Bool?

        public init(auto: Bool? = nil) { self.auto = auto }
    }

    // MARK: - Top level

    public var playback: Playback
    public var equalizer: Equalizer
    public var audioBlobs: AudioBlobs
    public var appearance: Appearance
    public var downloads: Downloads
    public var sing: Sing
    public var lyrics: Lyrics
    public var haptics: Haptics
    public var audioAnalysis: AudioAnalysis

    public init(
        playback: Playback = Playback(),
        equalizer: Equalizer = Equalizer(),
        audioBlobs: AudioBlobs = AudioBlobs(),
        appearance: Appearance = Appearance(),
        downloads: Downloads = Downloads(),
        sing: Sing = Sing(),
        lyrics: Lyrics = Lyrics(),
        haptics: Haptics = Haptics(),
        audioAnalysis: AudioAnalysis = AudioAnalysis()
    ) {
        self.playback = playback
        self.equalizer = equalizer
        self.audioBlobs = audioBlobs
        self.appearance = appearance
        self.downloads = downloads
        self.sing = sing
        self.lyrics = lyrics
        self.haptics = haptics
        self.audioAnalysis = audioAnalysis
    }

    private enum CodingKeys: String, CodingKey {
        case playback, equalizer, audioBlobs, appearance, downloads, sing, lyrics, haptics, audioAnalysis
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            playback: (try? c.decode(Playback.self, forKey: .playback)) ?? Playback(),
            equalizer: (try? c.decode(Equalizer.self, forKey: .equalizer)) ?? Equalizer(),
            audioBlobs: (try? c.decode(AudioBlobs.self, forKey: .audioBlobs)) ?? AudioBlobs(),
            appearance: (try? c.decode(Appearance.self, forKey: .appearance)) ?? Appearance(),
            downloads: (try? c.decode(Downloads.self, forKey: .downloads)) ?? Downloads(),
            sing: (try? c.decode(Sing.self, forKey: .sing)) ?? Sing(),
            lyrics: (try? c.decode(Lyrics.self, forKey: .lyrics)) ?? Lyrics(),
            haptics: (try? c.decode(Haptics.self, forKey: .haptics)) ?? Haptics(),
            audioAnalysis: (try? c.decode(AudioAnalysis.self, forKey: .audioAnalysis)) ?? AudioAnalysis()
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
