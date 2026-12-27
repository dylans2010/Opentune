import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
@MainActor
final class SCPlaybackCoordinator {
    let player: Player
    let library: Library
    let siri: SiriManager

    init(player: Player, library: Library, siri: SiriManager) {
        self.player = player
        self.library = library
        self.siri = siri
    }

    func perform(_ request: SCControlRequest) async throws {
        try SCFeatureAvailabilityManager.ensureAvailable(for: request.action)
        switch request.action {
        case .playPause:
            guard siri.togglePlayback() else { throw SiriError.playbackUnavailable }
        case .resumePlayback:
            guard siri.resumePlayback() else { throw SiriError.playbackUnavailable }
        case .nextSong:
            guard siri.nextTrack() else { throw SiriError.queueEmpty }
        case .previousSong:
            guard siri.previousTrack() else { throw SiriError.queueEmpty }
        case .restartCurrentSong:
            _ = try siri.seek(.restart, seconds: 0)
        case .stopPlayback:
            try siri.stop()
        case .seekForward15:
            _ = try siri.seek(.forward, seconds: 15)
        case .seekBackward15:
            _ = try siri.seek(.backward, seconds: 15)
        case .increasePlaybackSpeed:
            _ = try siri.setSpeed(min(2, Double(player.speed) + 0.1))
        case .decreasePlaybackSpeed:
            _ = try siri.setSpeed(max(0.5, Double(player.speed) - 0.1))
        case .resetPlaybackSpeed:
            _ = try siri.setSpeed(1)
        case .shuffle:
            guard player.current != nil else { throw SiriError.nothingPlaying }
            try siri.applyShuffle(player.shuffled ? .off : .standard)
        case .repeatAll:
            guard player.current != nil else { throw SiriError.nothingPlaying }
            siri.setRepeat(player.repeatMode == .all ? .off : .all)
        case .repeatOne:
            guard player.current != nil else { throw SiriError.nothingPlaying }
            siri.setRepeat(player.repeatMode == .one ? .off : .one)
        case .intelligentShuffle:
            guard player.current != nil else { throw SiriError.nothingPlaying }
            if player.shuffled, player.shuffleMode == .intelligent {
                try siri.applyShuffle(.off)
            } else {
                try siri.applyShuffle(.smart)
            }
        case .playFavorites:
            _ = try await siri.playCollectionWithCleanMusic(.favorites, shuffle: nil)
        case .playDownloadedMusic:
            _ = try siri.playCollection(.downloads, shuffle: nil)
        case .playRecentlyPlayedMusic:
            _ = try siri.playCollection(.recentlyPlayed, shuffle: nil)
        case .playMostPlayedMusic:
            _ = try siri.playCollection(.mostPlayed, shuffle: nil)
        case .playRecentlyAddedMusic:
            _ = try siri.playCollection(.recentlyAdded, shuffle: nil)
        case .playAllSongs:
            _ = try siri.playCollection(.allSongs, shuffle: nil)
        case .playImportedMusic:
            _ = try siri.playCollection(.imported, shuffle: nil)
        case .playNotPlayedLately:
            _ = try siri.playCollection(.notPlayedLately, shuffle: nil)
        case .rediscoverMusic:
            _ = try await siri.playRecommendations(.rediscover)
        case .surpriseMe:
            _ = try await siri.startDJ(mode: .surprise, instruction: nil)
        case .startDJ:
            _ = try await siri.startDJ(mode: request.djMode?.listenifyMode ?? .forYou, instruction: nil)
        case .stopDJ:
            try siri.endDJ()
        case .toggleDJ:
            if DJSession.shared.isActive {
                try siri.endDJ()
            } else {
                _ = try await siri.startDJ(mode: request.djMode?.listenifyMode ?? .forYou, instruction: nil)
            }
        case .refreshDJQueue:
            _ = try await siri.refreshDJ()
        case .discoverNewMusic:
            _ = try await siri.playRecommendations(.discovery)
        case .playSimilarMusic:
            let song = try siri.currentSong()
            let songs = try await siri.similarSongs(to: song, limit: 40)
            try siri.start(songs, source: .named(String(localized: "Similar to \(song.title)"), icon: "waveform.path.ecg"))
        case .startPersonalizedRadio:
            _ = try await siri.createStationFromNowPlaying()
        case .favoriteCurrentSong:
            _ = try siri.setLiked(true, siri.currentSong())
        case .unfavoriteCurrentSong:
            _ = try siri.setLiked(false, siri.currentSong())
        case .toggleFavoriteCurrentSong:
            let song = try siri.currentSong()
            _ = try siri.setLiked(!library.isLiked(song), song)
        case .playSelectedPlaylist, .shuffleSelectedPlaylist:
            try await playPlaylist(request)
        case .addCurrentSongToPlaylist:
            try await addCurrentSongToPlaylist(request)
        case .playSelectedArtist:
            try await playArtist(request)
        case .playSelectedAlbum:
            try await playAlbum(request)
        case .toggleCleanMusic:
            _ = try siri.toggleCleanMusic()
        case .toggleSingMode:
            if player.singStemsActive || Player.singUserEnabled {
                try siri.exitSing()
            } else {
                try await enableSing()
            }
        case .toggleTransitionStudio:
            let enabled = !siri.isEnabled(.automaticTransitions)
            try siri.setAudioSetting(.automaticTransitions, enabled: enabled)
        case .cancelSleepTimer:
            player.sleep(inMinutes: nil)
        case .startSleepTimer:
            guard let duration = request.sleepDuration else { throw SCControlError.invalidConfiguration }
            if let minutes = duration.minutes {
                player.sleep(inMinutes: minutes)
            } else {
                player.sleepAtEndOfSong()
            }
        case .startSelectedRadioStation:
            guard let id = request.targetID else { throw SCControlError.invalidConfiguration }
            _ = try await siri.playRadioStation(id: id)
        case .toggleSelectedAudioEffect:
            guard let effect = request.audioEffect else { throw SCControlError.invalidConfiguration }
            try SCFeatureAvailabilityManager.ensureAvailable(for: effect)
            let setting = effect.listenifyAudioSetting
            try siri.setAudioSetting(setting, enabled: !siri.isEnabled(setting))
        case .openNowPlaying, .openLyrics, .openSearch, .openLibrary, .openDownloads, .openQueue, .openListeningStatistics, .openDJ:
            navigate(request.action)
        }
        siri.persist()
    }

    func setValue(_ action: SCToggleAction, value: Bool) async throws {
        try SCFeatureAvailabilityManager.ensureSystemControlsAvailable()
        switch action {
        case .cleanMusic:
            _ = try siri.setCleanMusicEnabled(value)
        case .singMode:
            if value {
                try await enableSing()
            } else if player.singStemsActive || Player.singUserEnabled {
                try siri.exitSing()
            }
        case .transitionStudio:
            try siri.setAudioSetting(.automaticTransitions, enabled: value)
        case .shuffle:
            guard player.current != nil else { throw SiriError.nothingPlaying }
            try siri.applyShuffle(value ? .standard : .off)
        }
        siri.persist()
    }

    private func playPlaylist(_ request: SCControlRequest) async throws {
        guard let id = request.targetID,
              let playlist = library.playlist(id),
              !playlist.songs.isEmpty else { throw SiriError.emptyPlaylist }
        let entity = siri.entity(playlist)
        let attributes: Set<ListenifyPlaybackAttribute> = request.action == .shuffleSelectedPlaylist ? [.shuffle] : []
        _ = try await siri.play(.playlist(entity), attributes: attributes, queueLocation: nil)
    }

    private func addCurrentSongToPlaylist(_ request: SCControlRequest) async throws {
        guard let id = request.targetID,
              let playlist = library.playlist(id) else { throw SiriError.playlistMissing }
        let song = try siri.currentSong()
        _ = try siri.add([song], to: siri.entity(playlist))
    }

    private func playArtist(_ request: SCControlRequest) async throws {
        guard let id = request.targetID else { throw SCControlError.invalidConfiguration }
        let entity = ListenifyArtist(id: id, name: "")
        _ = try await siri.play(.artist(entity), attributes: [], queueLocation: nil)
    }

    private func playAlbum(_ request: SCControlRequest) async throws {
        guard let id = request.targetID else { throw SCControlError.invalidConfiguration }
        let entity = ListenifyAlbum(id: id, title: "", artistName: "", songCount: 0)
        _ = try await siri.play(.album(entity), attributes: [], queueLocation: nil)
    }

    private func enableSing() async throws {
        guard FeatureFlags.isEnabled(FeatureFlags.sing) else { throw SCControlError.actionDisabled("Sing") }
        guard player.current != nil else { throw SiriError.nothingPlaying }
        switch player.singEligibility {
        case .eligible:
            break
        case .noSong:
            throw SiriError.nothingPlaying
        case .streamOnly:
            guard player.singBackendKind == .listenify else {
                throw SiriError.singUnavailable(String(localized: "This song can't be prepared for Sing."))
            }
            break
        case .localFileUnavailable:
            throw SiriError.singUnavailable(String(localized: "The downloaded file is missing."))
        case .unavailableWithCleanMusic:
            throw SiriError.singUnavailable(String(localized: "Sing is unavailable while this song uses Clean Music censorship."))
        }
        player.activateSingStemsForCurrentSong()
        let settled = try await siri.wait(upTo: .seconds(120)) {
            if self.player.singStemsActive { return true }
            if case .failed = self.player.singState { return true }
            return false
        }
        if player.singStemsActive { return }
        if case let .failed(error) = player.singState { throw error }
        guard settled else { throw SiriError.stillPreparing(String(localized: "Sing")) }
        throw SiriError.playbackUnavailable
    }

    private func navigate(_ action: SCControlAction) {
        switch action {
        case .openNowPlaying:
            siri.navigate(to: .nowPlaying)
        case .openLyrics:
            siri.navigate(to: .lyrics)
        case .openSearch:
            siri.navigate(to: .search)
        case .openLibrary:
            siri.navigate(to: .library)
        case .openDownloads:
            siri.navigate(to: .downloads)
        case .openQueue:
            siri.bridge.openQueue()
        case .openListeningStatistics:
            siri.navigate(to: .rewind)
        case .openDJ:
            siri.navigate(to: .dj)
        default:
            break
        }
    }
}

@available(iOS 27.3, *)
private extension SCDJMode {
    var listenifyMode: ListenifyDJMode {
        switch self {
        case .forYou: return .forYou
        case .discover: return .discover
        case .favorites: return .favorites
        case .rediscover: return .rediscover
        case .mix: return .mix
        case .mood: return .mood
        case .similar: return .similar
        case .energy: return .energy
        case .chill: return .chill
        case .focus: return .focus
        case .throwback: return .throwback
        case .surprise: return .surprise
        }
    }
}

@available(iOS 27.3, *)
private extension SCAudioEffect {
    var listenifyAudioSetting: ListenifyAudioSetting {
        switch self {
        case .equalizer: return .equalizer
        case .volumeNormalization: return .volumeNormalization
        case .gaplessPlayback: return .gapless
        case .monoAudio: return .monoAudio
        case .spatialAudio: return .spatialAudio
        case .autoplay: return .autoplay
        case .keepPitch: return .keepPitch
        }
    }
}
