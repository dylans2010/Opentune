import AppIntents
import Foundation
import OpenTuneCore
import UIKit

@available(iOS 27.0, *)
extension SiriManager {
    // MARK: Audio

    private var audioExperience: AudioExperienceService { AudioExperienceService.shared }

    func setAudioExperience(_ enabled: Bool) throws {
        try require(FeatureFlags.audioExperienceService, "Audio Experience")
        if audioExperience.settingsModel.configuration.isEnabled != enabled {
            audioExperience.settingsModel.configuration.isEnabled = enabled
        }
    }

    /// Writes the same player properties the Settings screens bind to, so the engine and UI update together.
    func setAudioSetting(_ setting: ListenifyAudioSetting, enabled: Bool) throws {
        switch setting {
        case .equalizer:
            try require(FeatureFlags.audioEffects, "Audio effects")
            player.eqEnabled = enabled
        case .volumeNormalization: player.loudness.isEnabled = enabled
        case .automaticTransitions:
            try require(FeatureFlags.transitions, "AutoMix")
            player.transitionProfile.automatic = enabled
        case .gapless:
            try require(FeatureFlags.transitions, "AutoMix")
            player.transitionProfile.gapless = enabled
        case .monoAudio:
            try require(FeatureFlags.audioEffects, "Audio effects")
            player.monoAudio = enabled
        case .effectsBypass:
            try require(FeatureFlags.audioEffects, "Audio effects")
            player.effectsBypassed = enabled
        case .losslessAudio: player.losslessAudio = enabled
        case .spatialAudio: player.spatialAudioEnabled = enabled
        case .autoplay: player.autoplay = enabled
        case .keepPitch: player.keepPitch = enabled
        }
    }

    func isEnabled(_ setting: ListenifyAudioSetting) -> Bool {
        switch setting {
        case .equalizer: player.eqEnabled
        case .volumeNormalization: player.loudness.isEnabled
        case .automaticTransitions: player.transitionProfile.automatic
        case .gapless: player.transitionProfile.gapless
        case .monoAudio: player.monoAudio
        case .effectsBypass: player.effectsBypassed
        case .losslessAudio: player.losslessAudio
        case .spatialAudio: player.spatialAudioEnabled
        case .autoplay: player.autoplay
        case .keepPitch: player.keepPitch
        }
    }

    func applyEqualizerPreset(_ entity: ListenifyEqualizerPreset) throws -> String {
        try require(FeatureFlags.audioEffects, "Audio effects")
        guard let preset = library.equalizerPresets.first(where: { $0.id == entity.id }) else { throw SiriError.presetMissing }
        player.applyEqualizerPreset(preset)
        if !player.eqEnabled { player.eqEnabled = true }
        return preset.name
    }

    func setCrossfade(seconds: Double) throws -> Double {
        try require(FeatureFlags.transitions, "AutoMix")
        guard seconds.isFinite, seconds >= 0, seconds <= 12 else {
            throw SiriError.nothingMatched(String(localized: "a crossfade between 0 and 12 seconds"))
        }
        player.transitionProfile.crossfadeDuration = seconds
        return player.transitionProfile.crossfadeDuration
    }

    func resetAudioSettings() {
        player.resetPlaybackDefaults()
    }

    // MARK: Clean Music

    func setCleanMusicEnabled(_ enabled: Bool) throws -> Bool {
        try require(FeatureFlags.musicCleanMode, "Clean Music")
        CleanMusicEngine.shared.setEnabled(enabled)
        return CleanMusicEngine.shared.configuration.enabled
    }

    func toggleCleanMusic() throws -> Bool {
        try require(FeatureFlags.musicCleanMode, "Clean Music")
        let engine = CleanMusicEngine.shared
        engine.setEnabled(!engine.configuration.enabled)
        return engine.configuration.enabled
    }

    func setCleanMusicSensitivity(_ sensitivity: ListenifyCleanMusicSensitivity) throws -> ListenifyCleanMusicSensitivity {
        try require(FeatureFlags.musicCleanMode, "Clean Music")
        CleanMusicEngine.shared.setSensitivity(sensitivity.value)
        return ListenifyCleanMusicSensitivity(CleanMusicEngine.shared.configuration.sensitivity)
    }

    func setCleanMusicMethod(_ method: ListenifyCleanMusicMethod) throws -> ListenifyCleanMusicMethod {
        try require(FeatureFlags.musicCleanMode, "Clean Music")
        CleanMusicEngine.shared.configuration.censorshipMethod = method.value
        return ListenifyCleanMusicMethod(CleanMusicEngine.shared.configuration.censorshipMethod)
    }

    func cleanMusicStatus() async throws -> (enabled: Bool, sensitivity: ListenifyCleanMusicSensitivity, method: ListenifyCleanMusicMethod, state: String) {
        try require(FeatureFlags.musicCleanMode, "Clean Music")
        let engine = CleanMusicEngine.shared
        await engine.refreshStatistics()
        return (
            engine.configuration.enabled,
            ListenifyCleanMusicSensitivity(engine.configuration.sensitivity),
            ListenifyCleanMusicMethod(engine.configuration.censorshipMethod),
            engine.state.badgeTitle ?? String(localized: "Ready")
        )
    }

    /// Describes only what is configured and, separately, what is really processing the current track.
    func audioStatus() -> String {
        var parts: [String] = []
        let presetName = library.equalizerPresets.first { $0.id == player.selectedPresetId }?.name
        if player.eqEnabled {
            parts.append(presetName.map { String(localized: "Equalizer on (\($0))") } ?? String(localized: "Equalizer on"))
        } else {
            parts.append(String(localized: "Equalizer off"))
        }
        parts.append(player.loudness.isEnabled ? String(localized: "volume normalization on") : String(localized: "volume normalization off"))
        parts.append(player.transitionProfile.automatic ? String(localized: "AutoMix on") : String(localized: "AutoMix off"))
        if player.transitionProfile.crossfadeDuration > 0 {
            parts.append(String(localized: "crossfade \(Int(player.transitionProfile.crossfadeDuration)) seconds"))
        }
        if FeatureFlags.isEnabled(FeatureFlags.audioExperienceService) {
            let on = audioExperience.settingsModel.configuration.isEnabled
            parts.append(on ? String(localized: "Audio Experience on") : String(localized: "Audio Experience off"))
        }
        var text = parts.joined(separator: ", ") + "."
        if player.current != nil {
            if player.effectsBypassed {
                text += " " + String(localized: "Effects are bypassed for the current song.")
            } else if player.effectsAreProcessing {
                text += " " + String(localized: "Effects are processing the current song.")
            } else {
                text += " " + String(localized: "The current song is playing without effect processing.")
            }
        }
        return text
    }

    // MARK: Lyrics and Sing

    func lyricsAvailability() throws -> String {
        try require(FeatureFlags.lyrics, "Lyrics")
        let song = try currentSong()
        if player.lyricsLoading { return String(localized: "Listenify is still looking for lyrics for \(song.title).") }
        guard player.lyrics != nil else { return String(localized: "Listenify has no lyrics for \(song.title).") }
        return String(localized: "Lyrics are available for \(song.title).")
    }

    func openLyrics(for entity: ListenifySong?) throws {
        try require(FeatureFlags.lyrics, "Lyrics")
        if let entity {
            let song = try song(for: entity)
            if player.current?.videoId != song.videoId {
                try start([song], source: .named(String(localized: "Siri"), icon: "waveform"))
            }
        } else {
            _ = try currentSong()
        }
        bridge.openLyrics()
    }

    func setLyricsTranslation(automatic: Bool?, languageCode: String?) throws -> String {
        try require(FeatureFlags.lyrics, "Lyrics")
        let defaults = UserDefaults.standard
        if let automatic {
            defaults.set(automatic, forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
        }
        if let code = languageCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
            let language = Locale.Language(identifier: code)
            guard let languageCode = language.languageCode?.identifier,
                  Locale.current.localizedString(forLanguageCode: languageCode) != nil else {
                throw SiriError.nothingMatched(String(localized: "a language for “\(code)”"))
            }
            defaults.set(language.minimalIdentifier, forKey: LyricsTranslationManager.preferredTargetLanguageDefaultsKey)
        }
        let stored = defaults.string(forKey: LyricsTranslationManager.preferredTargetLanguageDefaultsKey) ?? ""
        let name = stored.isEmpty
            ? String(localized: "the device language")
            : (Locale.current.localizedString(forIdentifier: stored) ?? stored)
        let isAutomatic = defaults.bool(forKey: LyricsTranslationManager.automaticTranslationDefaultsKey)
        return isAutomatic
            ? String(localized: "Lyrics translate automatically into \(name).")
            : String(localized: "Lyrics translate into \(name) when you ask for a translation.")
    }

    func exitSing() throws {
        try require(FeatureFlags.sing, "Sing")
        guard player.singStemsActive || Player.singUserEnabled else {
            throw SiriError.singUnavailable(String(localized: "Sing isn't on."))
        }
        player.disableSingForCurrentSong()
    }

    func openSing() throws {
        try require(FeatureFlags.sing, "Sing")
        switch player.singEligibility {
        case .eligible: break
        case .noSong: throw SiriError.nothingPlaying
        case .streamOnly: throw SiriError.singUnavailable(String(localized: "Download the song first."))
        case .localFileUnavailable: throw SiriError.singUnavailable(String(localized: "The downloaded file is missing."))
        case .unavailableWithCleanMusic: throw SiriError.singUnavailable(String(localized: "Sing is unavailable while this song is using Clean Music censorship."))
        }
        navigate(to: .singSettings)
    }

    // MARK: Navigation

    private func dismissCovers() {
        PlayerTransitionCoordinator.shared.close()
    }

    private func openLibrary(tab rawValue: String) {
        UserDefaults.standard.set(rawValue, forKey: "library.tab")
        dismissCovers()
        navigator.open(tab: .library, [])
    }

    func navigate(to screen: ListenifyScreen) {
        switch screen {
        case .home:
            dismissCovers()
            navigator.open(tab: .home, [])
        case .search: bridge.openSearch(query: nil)
        case .library:
            dismissCovers()
            navigator.open(tab: .library, [])
        case .nowPlaying, .queue: bridge.openNowPlaying()
        case .lyrics: bridge.openLyrics()
        case .likedSongs: push(.library(.likedSongs), tab: .library)
        case .downloads: openLibrary(tab: "Downloads")
        case .recentlyPlayed: openLibrary(tab: "Recents")
        case .playlists: openLibrary(tab: "Playlists")
        case .albums: openLibrary(tab: "Albums")
        case .artists: openLibrary(tab: "Artists")
        case .imported: push(.library(.imported), tab: .library)
        case .rewind: openLibrary(tab: "Statistics")
        case .rewindReplay: push(.statistics(.replay), tab: .library)
        case .listeningStreaks: push(.statistics(.streaks), tab: .library)
        case .listeningCharts: push(.statistics(.charts), tab: .library)
        case .listeningCalendar: push(.statistics(.calendar), tab: .library)
        case .dj:
            dismissCovers()
            navigator.present(.dj)
        case .radio: push(.route(.radio), tab: .search)
        case .moodStations: push(.browse(.moodStations), tab: .search)
        case .madeForYou: push(.browse(.madeForYou), tab: .search)
        case .rediscover: push(.browse(.rediscover), tab: .search)
        case .smartCollections: push(.browse(.smartCollections), tab: .search)
        case .offlineMixes: push(.browse(.offlineMixes), tab: .search)
        case .social: push(.social(.hub), tab: .home)
        case .sharedPlaylists: push(.social(.sharedPlaylists), tab: .home)
        case .collaborativePlaylists: push(.social(.collaborativePlaylists), tab: .home)
        case .musicRooms: push(.social(.musicRooms), tab: .home)
        case .blend: push(.social(.blend), tab: .home)
        case .friends: push(.social(.friends), tab: .home)
        case .settings: push(.settings(.hub), tab: .home)
        case .playbackSettings: pushSettings(.playback)
        case .cleanMusicSettings: pushSettings(.cleanMusic)
        case .audioExperienceSettings: pushSettings(.audioExperience)
        case .audioEffectsSettings: pushSettings(.audioEffects)
        case .autoMixSettings: pushSettings(.transitionStudio)
        case .smartShuffleSettings: pushSettings(.smartShuffle)
        case .downloadSettings: pushSettings(.downloads)
        case .lyricsSettings: pushSettings(.lyrics)
        case .singSettings: pushSettings(.sing)
        case .djVoiceSettings: pushSettings(.djVoice)
        case .musicMemorySettings: pushSettings(.musicMemory)
        case .privacySettings: pushSettings(.privacy)
        case .siriSettings: pushSettings(.siri)
        case .transfer: NotificationCenter.default.post(name: .openTuneOpenTransfer, object: nil)
        }
    }

    /// The feature flag a screen depends on, checked before navigating.
    func requirement(for screen: ListenifyScreen) -> (flag: String, name: LocalizedStringResource)? {
        switch screen {
        case .rewind, .rewindReplay, .listeningStreaks, .listeningCharts, .listeningCalendar: (FeatureFlags.listeningStatistics, "Rewind")
        case .dj: (FeatureFlags.dj, "The DJ")
        case .radio: (FeatureFlags.radio, "Radio")
        case .moodStations: (FeatureFlags.moodStations, "Mood Stations")
        case .rediscover: (FeatureFlags.rediscover, "Rediscover")
        case .offlineMixes: (FeatureFlags.offlineMix, "Offline Mix")
        case .social, .friends: (FeatureFlags.socialFeatures, "Social")
        case .sharedPlaylists: (FeatureFlags.socialSharedPlaylists, "Shared Playlists")
        case .collaborativePlaylists: (FeatureFlags.socialCollaborativePlaylists, "Collaborative Playlists")
        case .musicRooms: (FeatureFlags.socialMusicRooms, "Music Rooms")
        case .blend: (FeatureFlags.socialBlend, "Blend")
        case .smartShuffleSettings: (FeatureFlags.smartShuffle, "Smart Shuffle")
        case .audioExperienceSettings: (FeatureFlags.audioExperienceService, "Audio Experience")
        case .singSettings: (FeatureFlags.sing, "Sing")
        case .cleanMusicSettings: (FeatureFlags.musicCleanMode, "Clean Music")
        case .djVoiceSettings: (FeatureFlags.djVoice, "DJ Voice")
        case .lyrics, .lyricsSettings: (FeatureFlags.lyrics, "Lyrics")
        case .transfer: (FeatureFlags.openShare, "Transfer")
        default: nil
        }
    }

    func open(_ screen: ListenifyScreen) throws {
        if let requirement = requirement(for: screen) { try require(requirement.flag, requirement.name) }
        if screen == .lyrics || screen == .queue { _ = try currentSong() }
        navigate(to: screen)
    }

    private func push(_ destination: SiriNavigator.Destination, tab: AppTab) {
        dismissCovers()
        navigator.open(tab: tab, [destination])
    }

    private func pushSettings(_ destination: SettingsDestination) {
        dismissCovers()
        navigator.open(tab: .home, [.settings(.hub), .settings(destination)])
    }

    func open(_ item: ListenifyAudioItem) async throws {
        switch item {
        case let .playlist(entity):
            let playlist = try playlist(for: entity)
            push(.route(.playlist(id: playlist.id)), tab: .library)
        case let .artist(entity):
            let artist = try artist(for: entity)
            if let browseId = artist.browseId {
                push(.route(.artist(browseId: browseId)), tab: .library)
            } else {
                push(.library(.localCollection(title: artist.name, subtitle: String(localized: "\(artist.songs.count) songs"), songs: artist.songs)), tab: .library)
            }
        case let .album(entity):
            let album = try album(for: entity)
            push(.library(.localCollection(title: album.title, subtitle: album.artist, songs: album.songs)), tab: .library)
        case let .song(entity):
            let song = try song(for: entity)
            if player.current?.videoId != song.videoId {
                try start(
                    [song],
                    source: .named(String(localized: "Siri"), icon: "waveform"),
                    playbackOrigin: .siriSearch(selectedTrack: song, query: nil)
                )
            }
            bridge.openNowPlaying()
        case let .songCollection(entity):
            guard let mix = mix(entity.id) else { throw SiriError.mixMissing }
            push(.library(.localCollection(title: mix.title, subtitle: mix.summary, songs: mix.songs)), tab: .library)
        case let .liveRadioStation(entity):
            let station = try await radioStation(id: entity.id)
            push(.route(.radioStation(station)), tab: .search)
        case let .algorithmicRadioStation(entity):
            try require(FeatureFlags.moodStations, "Mood Stations")
            push(.intelligence(.station(id: entity.id)), tab: .search)
        }
    }

    // MARK: Social and sharing

    func shareURL(for song: Song) throws -> URL {
        guard !song.isLocalTrack, let url = URL(string: "https://music.youtube.com/watch?v=\(song.videoId)") else {
            throw SiriError.nothingMatched(String(localized: "a public link: imported files stay on this device"))
        }
        return url
    }

    func setPrivateListening(_ enabled: Bool) throws {
        try require(FeatureFlags.socialPresence, "Listening status")
        guard let social else { throw SiriError.servicesUnavailable }
        guard social.isSignedIn else { throw SiriError.signInRequired }
        social.incognitoListening = enabled
    }

    func setListeningHistory(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Library.recordHistoryKey)
    }

    // MARK: Feature status

    func featureStatus() -> String {
        func line(_ name: String, _ on: Bool) -> String { "\(name): \(on ? String(localized: "on") : String(localized: "off"))" }
        var lines = [
            line(String(localized: "Shuffle"), player.shuffled),
            line(String(localized: "Smart Shuffle"), shuffleSetting == .smart),
            line(String(localized: "DJ"), DJSession.shared.isActive),
            line(String(localized: "DJ Voice"), DJVoiceSettings.voiceEnabled),
            line(String(localized: "Autoplay"), player.autoplay),
            line(String(localized: "AutoMix"), player.transitionProfile.automatic),
            line(String(localized: "Equalizer"), player.eqEnabled),
            line(String(localized: "Volume normalization"), player.loudness.isEnabled),
            line(String(localized: "Listening history"), library.isRecordingHistory),
            line(String(localized: "Sing"), Player.singUserEnabled),
        ]
        if FeatureFlags.isEnabled(FeatureFlags.audioExperienceService) {
            lines.append(line(String(localized: "Audio Experience"), audioExperience.settingsModel.configuration.isEnabled))
        }
        return lines.joined(separator: "\n")
    }
}
