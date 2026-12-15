import Foundation

public struct BackupSettingsSnapshot: Codable, Hashable, Sendable {
    public struct General: Codable, Hashable, Sendable {
        public var language: String?
        public var region: String?
        public var startupTab: String?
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

        public var speed: Double?
        public var keepPitch: Bool?
        public var autoplay: Bool?
        public var gapless: Bool?
        public var monoAudio: Bool?
        public var stereoBalance: Double?
        public var repeatMode: RepeatMode?
        public var shuffleMode: ShuffleMode?
        public var shuffleIncludeRecommendations: Bool?
        public var cellularQuality: String?
        public var wifiOnlyQuality: String?
        public var defaultSleepMinutes: Int?
        public var sleepFadeSeconds: Double?
        public var lyricsPreview: Bool?
        public var animatedBackground: Bool?
        public var background: String?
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
                background: try? c.decode(String.self, forKey: .background),
                effectsBypassed: try c.decodeIfPresent(Bool.self, forKey: .effectsBypassed)
            )
        }
    }

    public struct AudioBlobs: Codable, Hashable, Sendable {
        public var audioEffects: AudioEffectsProfile?
        public var transitionProfile: TransitionProfile?
        public var loudness: LoudnessSettings?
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
        public static let colorSchemes: Set<String> = ["system", "light", "dark"]

        public var colorScheme: String?
        public var accentPreset: String?
        public var artworkColors: Bool?
        public var font: String?
        public var weight: String?
        public var hapticsEnabled: Bool?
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
        public var wifiOnly: Bool?

        public init(wifiOnly: Bool? = nil) { self.wifiOnly = wifiOnly }
    }

    public struct Sing: Codable, Hashable, Sendable {
        public static let vocalLevelRange: ClosedRange<Double> = 0 ... 1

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
        public static let fontSizes: Set<String> = ["small", "medium", "large"]

        public var fontSize: String?
        public var translateWith: String?
        public var translationAutomatic: Bool?
        public var translationMode: String?
        public var translationTargetLanguage: String?
        public var translationTargets: [String: String]?
        public var translationEngine: String?

        public init(
            fontSize: String? = nil,
            translateWith: String? = nil,
            translationAutomatic: Bool? = nil,
            translationMode: String? = nil,
            translationTargetLanguage: String? = nil,
            translationTargets: [String: String]? = nil,
            translationEngine: String? = nil
        ) {
            self.fontSize = fontSize.flatMap { Self.fontSizes.contains($0) ? $0 : nil }
            self.translateWith = translateWith
            self.translationAutomatic = translationAutomatic
            self.translationMode = translationMode
            self.translationTargetLanguage = translationTargetLanguage
            self.translationTargets = translationTargets
            self.translationEngine = translationEngine
        }

        private enum CodingKeys: String, CodingKey {
            case fontSize, translateWith, translationAutomatic, translationMode
            case translationTargetLanguage, translationTargets, translationEngine
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                fontSize: try? c.decode(String.self, forKey: .fontSize),
                translateWith: try c.decodeIfPresent(String.self, forKey: .translateWith),
                translationAutomatic: try c.decodeIfPresent(Bool.self, forKey: .translationAutomatic),
                translationMode: try c.decodeIfPresent(String.self, forKey: .translationMode),
                translationTargetLanguage: try c.decodeIfPresent(String.self, forKey: .translationTargetLanguage),
                translationTargets: try c.decodeIfPresent([String: String].self, forKey: .translationTargets),
                translationEngine: try c.decodeIfPresent(String.self, forKey: .translationEngine)
            )
        }
    }

    public struct Library: Codable, Hashable, Sendable {
        public var layoutGrid: Bool?
        public var tab: String?
        public var sortField: String?
        public var sortAscending: Bool?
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
        public static let strengths: Set<String> = ["light", "medium", "strong"]

        public var musicEnabled: Bool?
        public var audioReactiveEnabled: Bool?
        public var audioReactiveStreamedSongs: Bool?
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
                audioReactiveStrength: try? c.decode(String.self, forKey: .audioReactiveStrength)
            )
        }
    }

    public struct Privacy: Codable, Hashable, Sendable {
        public var recordHistory: Bool?

        public init(recordHistory: Bool? = nil) { self.recordHistory = recordHistory }
    }

    public struct DJ: Codable, Hashable, Sendable {
        public var showExplanations: Bool?
        public var useVoiceModel: Bool?
        public var voiceProfiles: [DJVoiceProfile]?
        public var activeVoiceProfileId: UUID?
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
        public var auto: Bool?

        public init(auto: Bool? = nil) { self.auto = auto }
    }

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

    public var intelligentDownloads: IntelligentDownloadPreferences?
    public var musicMemoryEnabled: Bool?
    public var openShareBackgroundSyncEnabled: Bool?
    public var audioProfiles: [AudioEffectsProfile]?
    public var transitions: TransitionLibrary?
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
