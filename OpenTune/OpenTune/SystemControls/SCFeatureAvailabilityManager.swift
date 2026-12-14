import Foundation
import OpenTuneCore

enum SCFeatureAvailabilityManager {
    static func ensureSystemControlsAvailable() throws {
        guard FeatureFlags.isEnabled(FeatureFlags.appIntents) else {
            throw SCControlError.actionDisabled("Siri and App Intents")
        }
        guard FeatureFlags.isEnabled(FeatureFlags.systemControls) else {
            throw SCControlError.actionDisabled("System Controls")
        }
    }

    static func ensureAvailable(for action: SCControlAction) throws {
        try ensureSystemControlsAvailable()
        let requirement: (flag: String, name: String)?
        switch action {
        case .intelligentShuffle:
            requirement = (FeatureFlags.smartShuffle, "Smart Shuffle")
        case .rediscoverMusic:
            requirement = (FeatureFlags.rediscover, "Rediscover")
        case .surpriseMe, .startDJ, .stopDJ, .toggleDJ, .refreshDJQueue, .openDJ:
            requirement = (FeatureFlags.dj, "The DJ")
        case .discoverNewMusic, .playSimilarMusic:
            requirement = (FeatureFlags.recommendations, "Recommendations")
        case .startPersonalizedRadio, .startSelectedRadioStation:
            requirement = (FeatureFlags.radio, "Internet Radio")
        case .favoriteCurrentSong, .unfavoriteCurrentSong, .toggleFavoriteCurrentSong, .playFavorites:
            requirement = (FeatureFlags.likedSongs, "Liked Songs")
        case .increasePlaybackSpeed, .decreasePlaybackSpeed, .resetPlaybackSpeed:
            requirement = (FeatureFlags.playbackSpeed, "Playback speed")
        case .playNotPlayedLately:
            requirement = (FeatureFlags.rediscover, "Rediscover")
        case .playSelectedPlaylist, .shuffleSelectedPlaylist, .addCurrentSongToPlaylist:
            requirement = (FeatureFlags.playlists, "Playlists")
        case .toggleCleanMusic:
            requirement = (FeatureFlags.musicCleanMode, "Clean Music")
        case .toggleSingMode:
            requirement = (FeatureFlags.sing, "Sing")
        case .toggleTransitionStudio:
            requirement = (FeatureFlags.transitions, "AutoMix")
        case .openLyrics:
            requirement = (FeatureFlags.lyrics, "Lyrics")
        case .openDownloads, .playDownloadedMusic:
            requirement = (FeatureFlags.downloads, "Downloads")
        case .openListeningStatistics:
            requirement = (FeatureFlags.listeningStatistics, "Listening Statistics")
        default:
            requirement = nil
        }
        if let requirement, !FeatureFlags.isEnabled(requirement.flag) {
            throw SCControlError.actionDisabled(requirement.name)
        }
    }

    static func ensureAvailable(for effect: SCAudioEffect) throws {
        try ensureSystemControlsAvailable()
        let requirement: (flag: String, name: String)?
        switch effect {
        case .equalizer, .monoAudio, .spatialAudio, .keepPitch:
            requirement = (FeatureFlags.audioEffects, "Audio Effects")
        case .gaplessPlayback:
            requirement = (FeatureFlags.transitions, "AutoMix")
        default:
            requirement = nil
        }
        if let requirement, !FeatureFlags.isEnabled(requirement.flag) {
            throw SCControlError.actionDisabled(requirement.name)
        }
    }

    static func isAvailable(_ action: SCControlAction) -> Bool {
        (try? ensureAvailable(for: action)) != nil
    }
}
