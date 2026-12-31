import Foundation
import OpenShare
import OpenTuneCore
import WatchFaceKitCore

public struct BackupSettingsSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var general: General?
    public var appearance: Appearance?
    public var playback: Playback?
    public var lyrics: Lyrics?
    public var library: Library?
    public var downloads: Downloads?
    public var haptics: Haptics?
    public var privacy: Privacy?
    public var dj: DJ?
    public var sing: Sing?

    public var intelligentDownloads: IntelligentDownloadPreferences?
    public var musicMemoryEnabled: Bool?
    public var openShareBackgroundSyncEnabled: Bool?
    public var audioProfiles: [AudioEffectsProfile]?
    public var transitions: TransitionLibrary?
    public var sectionRepeat: [String: SavedRepeatSections]?
    /// Serialized SKSyncPayload — StyleKit styles ride the settings snapshot.
    public var styleKit: String?
    /// Base64 WFKDesignStoreDocument of saved Listenify watch face designs
    /// (no native .watchface binaries and nothing installed on Apple Watch).
    public var watchFaces: String?

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        general: General? = nil,
        appearance: Appearance? = nil,
        playback: Playback? = nil,
        lyrics: Lyrics? = nil,
        library: Library? = nil,
        downloads: Downloads? = nil,
        haptics: Haptics? = nil,
        privacy: Privacy? = nil,
        dj: DJ? = nil,
        sing: Sing? = nil,
        intelligentDownloads: IntelligentDownloadPreferences? = nil,
        musicMemoryEnabled: Bool? = nil,
        openShareBackgroundSyncEnabled: Bool? = nil,
        audioProfiles: [AudioEffectsProfile]? = nil,
        transitions: TransitionLibrary? = nil,
        sectionRepeat: [String: SavedRepeatSections]? = nil,
        styleKit: String? = nil,
        watchFaces: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.general = general
        self.appearance = appearance
        self.playback = playback
        self.lyrics = lyrics
        self.library = library
        self.downloads = downloads
        self.haptics = haptics
        self.privacy = privacy
        self.dj = dj
        self.sing = sing
        self.intelligentDownloads = intelligentDownloads
        self.musicMemoryEnabled = musicMemoryEnabled
        self.openShareBackgroundSyncEnabled = openShareBackgroundSyncEnabled
        self.audioProfiles = audioProfiles
        self.transitions = transitions
        self.sectionRepeat = sectionRepeat
        self.styleKit = styleKit
        self.watchFaces = watchFaces
    }

    public struct General: Codable, Sendable, Equatable {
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
    }

    public struct Appearance: Codable, Sendable, Equatable {
        public var colorScheme: String?
        public var artworkColors: Bool?
        public var animatedBackground: Bool?
        public var hapticsEnabled: Bool?
        public var font: String?
        public var weight: String?
        public var motionArtwork: String?
        public var accentPreset: String?
        public init(
            colorScheme: String? = nil, artworkColors: Bool? = nil, animatedBackground: Bool? = nil,
            hapticsEnabled: Bool? = nil, font: String? = nil, weight: String? = nil,
            motionArtwork: String? = nil, accentPreset: String? = nil
        ) {
            self.colorScheme = colorScheme
            self.artworkColors = artworkColors
            self.animatedBackground = animatedBackground
            self.hapticsEnabled = hapticsEnabled
            self.font = font
            self.weight = weight
            self.motionArtwork = motionArtwork
            self.accentPreset = accentPreset
        }
    }

    public struct Playback: Codable, Sendable, Equatable {
        public var background: String?
        public var defaultSleepMinutes: Int?
        public var repeatMode: String?
        public var shuffleMode: String?
        public var speed: Float?
        public var keepPitch: Bool?
        public var autoplay: Bool?
        public var sleepFadeSeconds: Int?
        public var wifiOnlyQuality: String?
        public var cellularQuality: String?
        public var effectsBypassed: Bool?
        public var shuffleIncludeRecommendations: Bool?
        public var audioEffects: AudioEffectsProfile?
        public var transitionProfile: TransitionProfile?
        public var loudness: LoudnessSettings?
        public init(
            background: String? = nil, defaultSleepMinutes: Int? = nil, repeatMode: String? = nil,
            shuffleMode: String? = nil, speed: Float? = nil, keepPitch: Bool? = nil,
            autoplay: Bool? = nil, sleepFadeSeconds: Int? = nil, wifiOnlyQuality: String? = nil,
            cellularQuality: String? = nil, effectsBypassed: Bool? = nil,
            shuffleIncludeRecommendations: Bool? = nil, audioEffects: AudioEffectsProfile? = nil,
            transitionProfile: TransitionProfile? = nil, loudness: LoudnessSettings? = nil
        ) {
            self.background = background
            self.defaultSleepMinutes = defaultSleepMinutes
            self.repeatMode = repeatMode
            self.shuffleMode = shuffleMode
            self.speed = speed
            self.keepPitch = keepPitch
            self.autoplay = autoplay
            self.sleepFadeSeconds = sleepFadeSeconds
            self.wifiOnlyQuality = wifiOnlyQuality
            self.cellularQuality = cellularQuality
            self.effectsBypassed = effectsBypassed
            self.shuffleIncludeRecommendations = shuffleIncludeRecommendations
            self.audioEffects = audioEffects
            self.transitionProfile = transitionProfile
            self.loudness = loudness
        }

        private enum CodingKeys: String, CodingKey {
            case background, defaultSleepMinutes, shuffleMode, speed, keepPitch, autoplay
            case sleepFadeSeconds, wifiOnlyQuality, cellularQuality, effectsBypassed
            case shuffleIncludeRecommendations, audioEffects, transitionProfile, loudness
            case repeatMode = "repeat"
        }
    }

    public struct Lyrics: Codable, Sendable, Equatable {
        public var fontSize: String?
        public var lyricsPreview: Bool?
        public var translationAutomatic: Bool?
        public var translationMode: String?
        public var translationTargetLanguage: String?
        public var translationTargets: [String: String]?
        public var translationEngine: String?
        public init(
            fontSize: String? = nil, lyricsPreview: Bool? = nil, translationAutomatic: Bool? = nil,
            translationMode: String? = nil, translationTargetLanguage: String? = nil,
            translationTargets: [String: String]? = nil,
            translationEngine: String? = nil
        ) {
            self.fontSize = fontSize
            self.lyricsPreview = lyricsPreview
            self.translationAutomatic = translationAutomatic
            self.translationMode = translationMode
            self.translationTargetLanguage = translationTargetLanguage
            self.translationTargets = translationTargets
            self.translationEngine = translationEngine
        }
    }

    public struct Library: Codable, Sendable, Equatable {
        public var layoutGrid: Bool?
        public var tab: String?
        public var sortField: String?
        public var sortAscending: Bool?
        public var personalizationEnabled: Bool?
        public init(
            layoutGrid: Bool? = nil, tab: String? = nil, sortField: String? = nil,
            sortAscending: Bool? = nil, personalizationEnabled: Bool? = nil
        ) {
            self.layoutGrid = layoutGrid
            self.tab = tab
            self.sortField = sortField
            self.sortAscending = sortAscending
            self.personalizationEnabled = personalizationEnabled
        }
    }

    public struct Downloads: Codable, Sendable, Equatable {
        public var wifiOnly: Bool?
        public init(wifiOnly: Bool? = nil) { self.wifiOnly = wifiOnly }
    }

    public struct Haptics: Codable, Sendable, Equatable {
        public var musicEnabled: Bool?
        public var audioReactiveEnabled: Bool?
        public var audioReactiveStreamedSongs: Bool?
        public var audioReactiveStrength: String?
        public init(
            musicEnabled: Bool? = nil, audioReactiveEnabled: Bool? = nil,
            audioReactiveStreamedSongs: Bool? = nil, audioReactiveStrength: String? = nil
        ) {
            self.musicEnabled = musicEnabled
            self.audioReactiveEnabled = audioReactiveEnabled
            self.audioReactiveStreamedSongs = audioReactiveStreamedSongs
            self.audioReactiveStrength = audioReactiveStrength
        }
    }

    public struct Privacy: Codable, Sendable, Equatable {
        public var recordHistory: Bool?
        public init(recordHistory: Bool? = nil) { self.recordHistory = recordHistory }
    }

    public struct DJ: Codable, Sendable, Equatable {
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
    }

    public struct Sing: Codable, Sendable, Equatable {
        public var vocalLevel: Double?
        public init(vocalLevel: Double? = nil) { self.vocalLevel = vocalLevel }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, general, appearance, playback, lyrics, library, downloads
        case haptics, privacy, dj, sing, intelligentDownloads, musicMemoryEnabled
        case openShareBackgroundSyncEnabled, audioProfiles, transitions, sectionRepeat
        case styleKit, watchFaces
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        general = try c.decodeIfPresent(General.self, forKey: .general)
        appearance = try c.decodeIfPresent(Appearance.self, forKey: .appearance)
        playback = try c.decodeIfPresent(Playback.self, forKey: .playback)
        lyrics = try c.decodeIfPresent(Lyrics.self, forKey: .lyrics)
        library = try c.decodeIfPresent(Library.self, forKey: .library)
        downloads = try c.decodeIfPresent(Downloads.self, forKey: .downloads)
        haptics = try c.decodeIfPresent(Haptics.self, forKey: .haptics)
        privacy = try c.decodeIfPresent(Privacy.self, forKey: .privacy)
        dj = try c.decodeIfPresent(DJ.self, forKey: .dj)
        sing = try c.decodeIfPresent(Sing.self, forKey: .sing)
        intelligentDownloads = try c.decodeIfPresent(IntelligentDownloadPreferences.self, forKey: .intelligentDownloads)
        musicMemoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .musicMemoryEnabled)
        openShareBackgroundSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .openShareBackgroundSyncEnabled)
        audioProfiles = try c.decodeIfPresent([AudioEffectsProfile].self, forKey: .audioProfiles)
        transitions = try c.decodeIfPresent(TransitionLibrary.self, forKey: .transitions)
        sectionRepeat = try c.decodeIfPresent([String: SavedRepeatSections].self, forKey: .sectionRepeat)
        styleKit = try c.decodeIfPresent(String.self, forKey: .styleKit)
        watchFaces = try c.decodeIfPresent(String.self, forKey: .watchFaces)
    }
}

public struct BackupSettingsSkippedKey: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public var key: String
    public var reason: String
    public init(key: String, reason: String) {
        self.key = key
        self.reason = reason
    }
}

public struct BackupSettingsCollectReport: Sendable, Equatable {
    public var skipped: [BackupSettingsSkippedKey]
    public init(skipped: [BackupSettingsSkippedKey] = []) { self.skipped = skipped }
}

public struct BackupSettingsApplyReport: Sendable, Equatable {
    public var appliedCount: Int
    public var skipped: [BackupSettingsSkippedKey]
    public var restartNotes: [String]
    public init(appliedCount: Int = 0, skipped: [BackupSettingsSkippedKey] = [], restartNotes: [String] = []) {
        self.appliedCount = appliedCount
        self.skipped = skipped
        self.restartNotes = restartNotes
    }
}

@MainActor
public enum BackupSettingsCollector {
    public static func collect(openShareStorage: OpenShareStorage?) async -> (snapshot: BackupSettingsSnapshot, report: BackupSettingsCollectReport) {
        var skipped: [BackupSettingsSkippedKey] = []
        let defaults = UserDefaults.standard

        func string(_ key: String) -> String? { defaults.string(forKey: key) }
        func bool(_ key: String) -> Bool? { defaults.object(forKey: key) as? Bool }
        func int(_ key: String) -> Int? { defaults.object(forKey: key) as? Int }
        func float(_ key: String) -> Float? { defaults.object(forKey: key) as? Float }
        func double(_ key: String) -> Double? { defaults.object(forKey: key) as? Double }

        func blob<Value: Decodable>(_ type: Value.Type, key: String) -> Value? {
            guard let data = defaults.data(forKey: key) else { return nil }
            do {
                return try JSONDecoder().decode(Value.self, from: data)
            } catch {
                skipped.append(BackupSettingsSkippedKey(key: key, reason: "Stored value could not be read; left out of the backup."))
                return nil
            }
        }

        var snapshot = BackupSettingsSnapshot()
        snapshot.general = BackupSettingsSnapshot.General(
            language: string("general.language"),
            region: string("general.region"),
            startupTab: string("general.startupTab"),
            restoreSession: bool("general.restoreSession")
        )
        snapshot.appearance = BackupSettingsSnapshot.Appearance(
            colorScheme: string("appearance.colorScheme"),
            artworkColors: bool("appearance.artworkColors"),
            animatedBackground: bool("player.animatedBackground"),
            hapticsEnabled: bool(Haptics.enabledKey),
            font: string("appearance.font"),
            weight: string("appearance.weight"),
            motionArtwork: string(MotionArtworkPreference.storageKey),
            accentPreset: string(AppTheme.accentStorageKey)
        )
        snapshot.playback = BackupSettingsSnapshot.Playback(
            background: string("player.background"),
            defaultSleepMinutes: int("player.defaultSleepMinutes"),
            repeatMode: string("player.repeat"),
            shuffleMode: string("player.shuffleMode"),
            speed: float("player.speed"),
            keepPitch: bool("player.keepPitch"),
            autoplay: bool("player.autoplay"),
            sleepFadeSeconds: int("player.sleepFadeSeconds"),
            wifiOnlyQuality: string("player.wifiOnlyQuality"),
            cellularQuality: string("player.cellularQuality"),
            effectsBypassed: bool("player.effectsBypassed"),
            shuffleIncludeRecommendations: bool(SmartShuffleController.includeKey),
            audioEffects: blob(AudioEffectsProfile.self, key: "player.audioEffects"),
            transitionProfile: blob(TransitionProfile.self, key: "player.transitionProfile"),
            loudness: blob(LoudnessSettings.self, key: "player.loudness")
        )
        snapshot.lyrics = BackupSettingsSnapshot.Lyrics(
            fontSize: string("lyrics.fontSize"),
            lyricsPreview: bool("player.lyricsPreview"),
            translationAutomatic: bool(LyricsTranslationManager.automaticTranslationDefaultsKey),
            translationMode: string(LyricsTranslationManager.translationModeDefaultsKey),
            translationTargetLanguage: string(LyricsTranslationManager.preferredTargetLanguageDefaultsKey),
            translationTargets: defaults.dictionary(forKey: LyricsTranslationManager.languageTargetsDefaultsKey) as? [String: String],
            translationEngine: string(LyricsTranslationManager.translationEngineDefaultsKey)
        )
        snapshot.library = BackupSettingsSnapshot.Library(
            layoutGrid: bool("library.layoutGrid"),
            tab: string("library.tab"),
            sortField: string("library.sortField"),
            sortAscending: bool("library.sortAscending"),
            personalizationEnabled: bool("discovery.personalizationEnabled")
        )
        snapshot.downloads = BackupSettingsSnapshot.Downloads(wifiOnly: bool("downloads.wifiOnly"))
        snapshot.haptics = BackupSettingsSnapshot.Haptics(
            musicEnabled: bool(MusicHapticsManager.systemEnabledKey),
            audioReactiveEnabled: bool(MusicHapticsManager.audioReactiveEnabledKey),
            audioReactiveStreamedSongs: bool(MusicHapticsManager.streamedSongsKey),
            audioReactiveStrength: string(MusicHapticsManager.strengthKey)
        )
        snapshot.privacy = BackupSettingsSnapshot.Privacy(recordHistory: bool(Library.recordHistoryKey))
        let voiceDocument = await AudioDocumentFile.read(
            DJVoiceProfileStoreDocument.self,
            from: AudioDocumentFile.url(folder: "DJVoice", file: "profiles.json")
        )
        snapshot.dj = BackupSettingsSnapshot.DJ(
            showExplanations: bool(DJSession.explanationsKey),
            useVoiceModel: bool("djvoice.useVoiceModel"),
            voiceProfiles: voiceDocument?.profiles,
            activeVoiceProfileId: voiceDocument?.activeProfileId,
            favoriteVoiceIds: voiceDocument.map { Array($0.favoriteVoiceIds) }
        )
        snapshot.sing = BackupSettingsSnapshot.Sing(vocalLevel: double("sing.vocalLevel"))

        snapshot.intelligentDownloads = await IntelligentDownloadLedgerStore.shared.preferences()
        snapshot.musicMemoryEnabled = MusicMemoryManager.shared.isEnabled
        snapshot.openShareBackgroundSyncEnabled = await readOpenShareBackgroundSync(storage: openShareStorage)
        if let profiles = await AudioDocumentFile.read(AudioProfileLibrary.self, from: AudioDocumentFile.url(folder: "AudioProfiles", file: "profiles.json")) {
            snapshot.audioProfiles = profiles.profiles
        }
        snapshot.transitions = await AudioDocumentFile.read(TransitionLibrary.self, from: AudioDocumentFile.url(folder: "Transitions", file: "transitions.json"))
        snapshot.sectionRepeat = await AudioDocumentFile.read([String: SavedRepeatSections].self, from: AudioDocumentFile.url(folder: "SectionRepeat", file: "sections.json"))

        // StyleKit styles sync only while the experimental feature itself is
        // enabled. With the flag off, reading the manager would initialize it.
        if StyleKitRuntimeGate.isEnabled, SKStyleManager.shared.settings.synchronizeStyles {
            snapshot.styleKit = SKSynchronizationEngine.shared.capture()
        }

        // Create Watch Face designs ride the settings backup while the feature
        // is on and the user allows syncing saved designs. Only the Listenify
        // design document is included: native .watchface binaries and anything
        // installed on Apple Watch are never part of a backup.
        if FeatureFlags.isEnabled(FeatureFlags.createWatchFace) {
            snapshot.watchFaces = await MainActor.run { () -> String? in
                let manager = WFKManager.shared
                guard manager.configuration.preferences.syncSavedDesigns else { return nil }
                let document = WFKDesignStoreDocument(designs: manager.designs, nativeTemplates: [])
                guard let data = try? WFKDesignStoreCodec.encode(document),
                      data.count <= 512 * 1024 else { return nil }
                return data.base64EncodedString()
            }
        }

        return (snapshot, BackupSettingsCollectReport(skipped: skipped))
    }

    @discardableResult
    static func apply(
        _ snapshot: BackupSettingsSnapshot,
        player: Player,
        haptics: MusicHapticsManager,
        openShareStorage: OpenShareStorage?
    ) async -> BackupSettingsApplyReport {
        var applied = 0
        var skipped: [BackupSettingsSkippedKey] = []
        var restartNotes: [String] = []
        let defaults = UserDefaults.standard

        func setString(_ value: String?, key: String, valid: (String) -> Bool = { !$0.isEmpty }) {
            guard let value else { return }
            guard valid(value) else {
                skipped.append(BackupSettingsSkippedKey(key: key, reason: "Value is not valid for this setting; kept the current value."))
                return
            }
            defaults.set(value, forKey: key)
            applied += 1
        }
        func setBool(_ value: Bool?, key: String) {
            guard let value else { return }
            defaults.set(value, forKey: key)
            applied += 1
        }

        if let general = snapshot.general {
            setString(general.language, key: "general.language")
            setString(general.region, key: "general.region")
            setString(general.startupTab, key: "general.startupTab") { AppTab(rawValue: $0) != nil }
            setBool(general.restoreSession, key: "general.restoreSession")
        }

        if let appearance = snapshot.appearance {
            setString(appearance.colorScheme, key: "appearance.colorScheme") { ["system", "light", "dark"].contains($0) }
            setBool(appearance.artworkColors, key: "appearance.artworkColors")
            setBool(appearance.animatedBackground, key: "player.animatedBackground")
            setBool(appearance.hapticsEnabled, key: Haptics.enabledKey)
            setString(appearance.font, key: "appearance.font")
            setString(appearance.weight, key: "appearance.weight")
            setString(appearance.motionArtwork, key: MotionArtworkPreference.storageKey) { MotionArtworkPreference(rawValue: $0) != nil }
            if let presetRaw = appearance.accentPreset {
                if let preset = AppTheme.AccentPreset(rawValue: presetRaw) {
                    AccentStore.shared.select(preset)
                    applied += 1
                } else {
                    skipped.append(BackupSettingsSkippedKey(key: "appearance.accentPreset", reason: "Unknown accent preset; kept the current accent."))
                }
            }
        }

        if let playback = snapshot.playback {
            setString(playback.background, key: "player.background")
            if let minutes = playback.defaultSleepMinutes {
                if minutes >= 0 {
                    defaults.set(minutes, forKey: "player.defaultSleepMinutes")
                    applied += 1
                } else {
                    skipped.append(BackupSettingsSkippedKey(key: "player.defaultSleepMinutes", reason: "Negative sleep time; kept the current value."))
                }
            }
            if let raw = playback.repeatMode {
                if let mode = RepeatMode(rawValue: raw) {
                    player.repeatMode = mode
                    applied += 1
                } else {
                    skipped.append(BackupSettingsSkippedKey(key: "player.repeat", reason: "Unknown repeat mode; kept the current mode."))
                }
            }
            if let raw = playback.shuffleMode {
                if let mode = ShuffleMode(rawValue: raw) {
                    player.shuffleMode = mode
                    applied += 1
                } else {
                    skipped.append(BackupSettingsSkippedKey(key: "player.shuffleMode", reason: "Unknown shuffle mode; kept the current mode."))
                }
            }
            if let speed = playback.speed {
                player.speed = max(0.5, min(2.0, speed))
                applied += 1
            }
            if let keepPitch = playback.keepPitch {
                player.keepPitch = keepPitch
                applied += 1
            }
            if let autoplay = playback.autoplay {
                player.autoplay = autoplay
                applied += 1
            }
            if let fade = playback.sleepFadeSeconds {
                player.sleepFadeSeconds = SleepFade.normalized(fade)
                applied += 1
            }
            if let quality = playback.wifiOnlyQuality, !quality.isEmpty {
                player.wifiOnlyQuality = quality
                applied += 1
            }
            if let quality = playback.cellularQuality, !quality.isEmpty {
                player.cellularQuality = quality
                applied += 1
            }
            if let bypassed = playback.effectsBypassed {
                player.effectsBypassed = bypassed
                applied += 1
            }
            if let include = playback.shuffleIncludeRecommendations {
                SmartShuffleController.shared.includeRecommendations = include
                applied += 1
            }
            if let effects = playback.audioEffects {
                player.audioEffects = effects.clamped()
                applied += 1
            }
            if let profile = playback.transitionProfile {
                player.transitionProfile = profile.clamped()
                applied += 1
            }
            if let loudness = playback.loudness {
                player.loudness = loudness
                applied += 1
            }
        }

        if let lyrics = snapshot.lyrics {
            setString(lyrics.fontSize, key: "lyrics.fontSize") { LyricsFontSize(rawValue: $0) != nil }
            setBool(lyrics.lyricsPreview, key: "player.lyricsPreview")
            setBool(lyrics.translationAutomatic, key: LyricsTranslationManager.automaticTranslationDefaultsKey)
            setString(lyrics.translationMode, key: LyricsTranslationManager.translationModeDefaultsKey) { LyricsTranslationMode(rawValue: $0) != nil }
            setString(lyrics.translationTargetLanguage, key: LyricsTranslationManager.preferredTargetLanguageDefaultsKey)
            if let targets = lyrics.translationTargets {
                LyricsTranslationManager.shared.languageTargets = targets
                applied += 1
            }
            setString(lyrics.translationEngine, key: LyricsTranslationManager.translationEngineDefaultsKey) { LyricsTranslationEngine(rawValue: $0) != nil }
        }

        if let library = snapshot.library {
            setBool(library.layoutGrid, key: "library.layoutGrid")
            setString(library.tab, key: "library.tab") { LibraryView.Tab(rawValue: $0) != nil }
            setString(library.sortField, key: "library.sortField") { LibraryView.SortField(rawValue: $0) != nil }
            setBool(library.sortAscending, key: "library.sortAscending")
            setBool(library.personalizationEnabled, key: "discovery.personalizationEnabled")
        }

        if let downloads = snapshot.downloads {
            setBool(downloads.wifiOnly, key: "downloads.wifiOnly")
        }

        if let hapticsSnapshot = snapshot.haptics {
            if let enabled = hapticsSnapshot.musicEnabled {
                haptics.isEnabled = enabled
                applied += 1
            }
            if let enabled = hapticsSnapshot.audioReactiveEnabled {
                haptics.isAudioReactiveEnabled = enabled
                applied += 1
            }
            if let streamed = hapticsSnapshot.audioReactiveStreamedSongs {
                haptics.analyzesStreamedSongs = streamed
                applied += 1
            }
            if let raw = hapticsSnapshot.audioReactiveStrength {
                if let strength = MusicHapticsStrength(rawValue: raw) {
                    haptics.strength = strength
                    applied += 1
                } else {
                    skipped.append(BackupSettingsSkippedKey(key: "haptics.audioReactive.strength", reason: "Unknown haptics strength; kept the current strength."))
                }
            }
        }

        if let privacy = snapshot.privacy {
            setBool(privacy.recordHistory, key: Library.recordHistoryKey)
        }

        if let dj = snapshot.dj {
            setBool(dj.showExplanations, key: DJSession.explanationsKey)
            setBool(dj.useVoiceModel, key: "djvoice.useVoiceModel")
            if let voiceProfiles = dj.voiceProfiles, !voiceProfiles.isEmpty {
                let favorites = Set((dj.favoriteVoiceIds ?? []).filter(DJVoiceCatalog.contains(id:)))
                let activeId = voiceProfiles.contains(where: { $0.id == dj.activeVoiceProfileId })
                    ? dj.activeVoiceProfileId
                    : voiceProfiles.first?.id
                let document = DJVoiceProfileStoreDocument(
                    profiles: voiceProfiles,
                    activeProfileId: activeId,
                    favoriteVoiceIds: favorites,
                    recentlyUsedVoiceIds: []
                )
                AudioDocumentFile.write(document, to: AudioDocumentFile.url(folder: "DJVoice", file: "profiles.json"))
                if let activeId {
                    defaults.set(activeId.uuidString, forKey: DJVoiceProfileManager.activeProfileDefaultsKey)
                }
                applied += 1
                restartNotes.append("DJ voice profiles apply after restarting Listenify.")
            }
        }

        if let sing = snapshot.sing, let level = sing.vocalLevel {
            player.singVocalLevel = max(0, min(1, level))
            applied += 1
        }

        if let preferences = snapshot.intelligentDownloads {
            await IntelligentDownloadLedgerStore.shared.setPreferences(preferences)
            applied += 1
        }
        if let enabled = snapshot.musicMemoryEnabled {
            MusicMemoryManager.shared.setEnabled(enabled)
            applied += 1
        }
        if let backgroundSync = snapshot.openShareBackgroundSyncEnabled {
            if await writeOpenShareBackgroundSync(backgroundSync, storage: openShareStorage) {
                applied += 1
                restartNotes.append("Open Share background sync applies after restarting Listenify.")
            } else {
                skipped.append(BackupSettingsSkippedKey(key: "openShare.backgroundSyncEnabled", reason: "Open Share sync file was not found or could not be updated."))
            }
        }
        if let profiles = snapshot.audioProfiles {
            let library = AudioProfileLibrary(profiles: profiles, assignments: [])
            AudioDocumentFile.write(library, to: AudioDocumentFile.url(folder: "AudioProfiles", file: "profiles.json"))
            applied += 1
            restartNotes.append("Audio profiles apply after restarting Listenify.")
        }
        if let transitions = snapshot.transitions {
            AudioDocumentFile.write(transitions, to: AudioDocumentFile.url(folder: "Transitions", file: "transitions.json"))
            applied += 1
            restartNotes.append("Transition presets and overrides apply after restarting Listenify.")
        }
        if let sections = snapshot.sectionRepeat {
            for (videoId, saved) in sections {
                await SectionRepeatStore.shared.set(saved, for: videoId)
            }
            applied += sections.count
        }
        if let styleKit = snapshot.styleKit, StyleKitRuntimeGate.isEnabled {
            SKSynchronizationEngine.shared.apply(payloadString: styleKit)
            applied += 1
        }
        if let encodedFaces = snapshot.watchFaces, FeatureFlags.isEnabled(FeatureFlags.createWatchFace) {
            let designs = await MainActor.run { () -> [WFKWatchFace]? in
                guard let data = Data(base64Encoded: encodedFaces),
                      let document = try? WFKDesignStoreCodec.decode(from: data) else { return nil }
                return Array(document.designs.prefix(WFKConstants.maxSavedDesigns))
            }
            if let designs, !designs.isEmpty {
                await MainActor.run {
                    let manager = WFKManager.shared
                    Task { @MainActor in
                        await manager.start(availability: WFKAppIntegration.availability)
                        manager.refreshFeatureState()
                        await manager.applyRemoteDesigns(designs, replaceAll: true)
                    }
                }
                applied += 1
                restartNotes.append("Saved Listenify watch faces apply in Create Watch Face; nothing is added to Apple Watch.")
            }
        }

        return BackupSettingsApplyReport(appliedCount: applied, skipped: skipped, restartNotes: restartNotes)
    }

    private static func readOpenShareBackgroundSync(storage: OpenShareStorage?) async -> Bool? {
        guard let storage else { return nil }
        let url = storage.syncDirectory.appendingPathComponent("links.json", isDirectory: false)
        return await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let settings = json["settings"] as? [String: Any]
            else { return nil }
            return settings["backgroundSyncEnabled"] as? Bool
        }.value
    }

    private static func writeOpenShareBackgroundSync(_ enabled: Bool, storage: OpenShareStorage?) async -> Bool {
        guard let storage else { return false }
        let url = storage.syncDirectory.appendingPathComponent("links.json", isDirectory: false)
        return await Task.detached(priority: .utility) {
            guard var json = (try? Data(contentsOf: url)).flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) else {
                return false
            }
            var settings = json["settings"] as? [String: Any] ?? [:]
            settings["backgroundSyncEnabled"] = enabled
            json["settings"] = settings
            guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else { return false }
            do {
                try data.write(to: url, options: .atomic)
                return true
            } catch {
                return false
            }
        }.value
    }
}
