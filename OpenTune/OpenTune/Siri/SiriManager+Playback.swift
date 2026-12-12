import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.0, *)
extension SiriManager {
    // MARK: Starting playback

    /// Starts a queue through the app's player and confirms the player really took it.
    func start(
        _ songs: [Song],
        at index: Int = 0,
        source: PlaybackSource,
        shuffle: ListenifyShuffleSetting? = nil,
        playbackOrigin: PlaybackOriginSnapshot? = nil
    ) throws {
        guard songs.indices.contains(index) else { throw SiriError.emptyCollection(source.title) }
        let first = songs[index]
        if isOffline, !(first.isLocalTrack || library.isDownloaded(first)) { throw SiriError.offline }
        player.play(songs, from: index, source: source, playbackOrigin: playbackOrigin)
        guard player.current?.videoId == first.videoId else { throw SiriError.playbackUnavailable }
        if let shuffle { try applyShuffle(shuffle) }
        persist()
    }

    func applyShuffle(_ setting: ListenifyShuffleSetting) throws {
        guard player.current != nil else { throw SiriError.nothingPlaying }
        switch setting {
        case .off:
            if player.shuffled { player.toggleShuffle() }
        case .standard:
            player.selectShuffleMode(.standard, enable: true)
        case .smart:
            try require(FeatureFlags.smartShuffle, "Smart Shuffle")
            player.selectShuffleMode(.intelligent, enable: true)
        }
        persist()
    }

    var shuffleSetting: ListenifyShuffleSetting {
        guard player.shuffled else { return .off }
        return player.shuffleMode == .intelligent && FeatureFlags.isEnabled(FeatureFlags.smartShuffle) ? .smart : .standard
    }

    func source(for playlist: LocalPlaylist) -> PlaybackSource {
        .route(title: playlist.name, icon: "music.note.list", route: .playlist(id: playlist.id))
    }

    func source(for artist: SiriEntityResolver.ArtistGroup) -> PlaybackSource {
        if let browseId = artist.browseId {
            return .route(title: artist.name, icon: "music.microphone", route: .artist(browseId: browseId))
        }
        return .named(artist.name, icon: "music.microphone")
    }

    /// Songs and a header source for any audio item. Radio and mood stations are handled by the caller.
    /// Artists that only exist in the catalogue get their songs fetched here, so "Play Drake"
    /// works even when Drake isn't in the library.
    func content(of item: ListenifyAudioItem) async throws -> (songs: [Song], source: PlaybackSource, name: String)? {
        switch item {
        case let .song(entity):
            let song = try song(for: entity)
            return ([song], .named(String(localized: "Siri"), icon: "waveform"), song.title)
        case let .album(entity):
            let album = try album(for: entity)
            return (album.songs, .named(album.title, icon: "square.stack"), album.title)
        case let .artist(entity):
            var artist = try artist(for: entity)
            if artist.songs.isEmpty {
                artist.songs = await catalogueSongs(for: artist)
                if !artist.songs.isEmpty {
                    resolver.updateCatalogArtist(key: artist.key, songs: artist.songs)
                }
            }
            guard !artist.songs.isEmpty else { throw SiriError.artistMissing }
            return (artist.songs, source(for: artist), artist.name)
        case let .playlist(entity):
            let playlist = try playlist(for: entity)
            guard !playlist.songs.isEmpty else { throw SiriError.emptyPlaylist }
            return (playlist.songs, source(for: playlist), playlist.name)
        case let .songCollection(entity):
            guard let mix = mix(entity.id) else { throw SiriError.mixMissing }
            return (mix.songs, .named(mix.title, icon: "sparkles.rectangle.stack"), mix.title)
        case .liveRadioStation, .algorithmicRadioStation:
            return nil
        }
    }

    /// Apple audio schema entry point: play, play next or play last, with shuffle and repeat attributes.
    func play(
        _ item: ListenifyAudioItem,
        attributes: Set<ListenifyPlaybackAttribute>,
        queueLocation: ListenifyQueueLocation?
    ) async throws -> String {
        switch item {
        case let .liveRadioStation(entity):
            return try await playRadioStation(id: entity.id)
        case let .algorithmicRadioStation(entity):
            return try await startMoodStation(id: entity.id)
        default:
            break
        }
        guard let content = try await content(of: item) else { throw SiriError.playbackUnavailable }
        if let queueLocation, player.current != nil {
            switch queueLocation {
            case .next:
                for song in content.songs.reversed() { player.playNext(song) }
            case .tail:
                player.addToQueue(content.songs)
            }
            persist()
            return content.name
        }
        let playbackOrigin: PlaybackOriginSnapshot?
        if case .song = item, content.songs.count == 1, let song = content.songs.first {
            playbackOrigin = .siriSearch(selectedTrack: song, query: nil)
        } else {
            playbackOrigin = nil
        }
        try start(
            content.songs,
            source: content.source,
            shuffle: attributes.contains(.shuffle) ? shuffleSettingForRequest : nil,
            playbackOrigin: playbackOrigin
        )
        if attributes.contains(.repeat) {
            player.repeatMode = content.songs.count == 1 ? .one : .all
        }
        return content.name
    }

    /// Songs for an artist the library doesn't know: the artist page when a browseId is known,
    /// a browseId lookup by name, then a plain song search filtered to the artist as last resort.
    private func catalogueSongs(for artist: SiriEntityResolver.ArtistGroup) async -> [Song] {
        guard !isOffline else { return [] }
        var browseId = artist.browseId
        if browseId == nil {
            browseId = await SearchKit.shared.artistBrowseID(named: artist.name)
        }
        if let browseId, let page = try? await MusicRepository.artist(browseId), !page.songs.isEmpty {
            resolver.remember(page.songs)
            return page.songs
        }
        let found = await SearchKit.shared.songs(matching: artist.name, limit: 25)
        let key = SiriEntityResolver.artistKey(artist.name)
        let byArtist = found.filter { MusicMemorySnapshot.key($0.artist).contains(key) }
        let songs = byArtist.isEmpty ? found : byArtist
        resolver.remember(songs)
        return songs
    }

    /// A shuffle request keeps the person's chosen shuffle mode (Smart Shuffle when that is their preference).
    private var shuffleSettingForRequest: ListenifyShuffleSetting {
        player.shuffleMode == .intelligent && FeatureFlags.isEnabled(FeatureFlags.smartShuffle) ? .smart : .standard
    }

    /// Starts a collection only after Clean Music has reached a real playback decision for its first track.
    /// This keeps Siri from confirming playback merely because a queue was installed while censorship is still preparing.
    func playCollectionWithCleanMusic(_ collection: ListenifyLibraryCollection, shuffle: ListenifyShuffleSetting?) async throws -> Int {
        let songs = songs(in: collection)
        guard !songs.isEmpty else {
            switch collection {
            case .favorites: throw SiriError.emptyFavorites
            case .downloads: throw SiriError.noDownloads
            default: throw SiriError.emptyCollection(collection.title)
            }
        }
        guard let first = songs.first else { throw SiriError.emptyCollection(collection.title) }
        let offlineURL = library.offline(first.videoId)?.url
        let decision = await CleanMusicEngine.shared.prepareForPlayback(first, offlineURL: offlineURL, interactive: true)
        switch decision.action {
        case .unfiltered, .useProcessed, .substitute:
            break
        case let .skip(reason), let .ask(reason):
            throw SiriError.appMessage(reason)
        }
        let source: PlaybackSource = collection == .favorites
            ? .library(title: collection.title, icon: collection.icon, destination: .likedSongs)
            : .named(collection.title, icon: collection.icon)
        try start(songs, source: source, shuffle: shuffle)
        return songs.count
    }

    func playCollection(_ collection: ListenifyLibraryCollection, shuffle: ListenifyShuffleSetting?) throws -> Int {
        let songs = songs(in: collection)
        guard !songs.isEmpty else {
            switch collection {
            case .favorites: throw SiriError.emptyFavorites
            case .downloads: throw SiriError.noDownloads
            default: throw SiriError.emptyCollection(collection.title)
            }
        }
        let source: PlaybackSource = collection == .favorites
            ? .library(title: collection.title, icon: collection.icon, destination: .likedSongs)
            : .named(collection.title, icon: collection.icon)
        try start(songs, source: source, shuffle: shuffle)
        return songs.count
    }

    /// Resolves the playlist first, then matches only inside its real contents. Never substitutes another song.
    func playSong(_ songEntity: ListenifySong, in playlistEntity: ListenifyPlaylist) throws -> Song {
        let playlist = try playlist(for: playlistEntity)
        guard !playlist.songs.isEmpty else { throw SiriError.emptyPlaylist }
        var index = playlist.songs.firstIndex { $0.videoId == songEntity.id }
        if index == nil {
            // The same recording can be stored under another identifier (catalogue vs. imported file).
            let wantedTitle = MusicMemorySnapshot.key(songEntity.title)
            let wantedArtist = SiriEntityResolver.artistKey(songEntity.artistName)
            index = playlist.songs.firstIndex {
                MusicMemorySnapshot.key($0.title) == wantedTitle && SiriEntityResolver.artistKey($0.artist) == wantedArtist
            }
        }
        guard let index else { throw SiriError.songNotInPlaylist(song: songEntity.title, playlist: playlist.name) }
        try start(playlist.songs, at: index, source: source(for: playlist))
        return playlist.songs[index]
    }

    // MARK: Transport

    func stop() throws {
        let radio = RadioPlaybackManager.shared
        if radio.isActive {
            radio.stop()
            return
        }
        guard player.current != nil else { throw SiriError.nothingPlaying }
        player.pause()
        player.sleep(inMinutes: nil)
        persist()
    }

    /// Returns the new position in seconds.
    func seek(_ mode: ListenifySeekMode, seconds: Double) throws -> Double {
        guard player.current != nil else { throw SiriError.nothingPlaying }
        let duration = player.duration
        let target: Double
        switch mode {
        case .restart: target = 0
        case .to: target = seconds
        case .forward: target = player.precisePosition + abs(seconds)
        case .backward: target = player.precisePosition - abs(seconds)
        }
        guard target.isFinite, mode != .to || (target >= 0 && (duration <= 0 || target <= duration)) else {
            throw SiriError.invalidPosition
        }
        let clamped = duration > 0 ? min(max(target, 0), max(duration - 1, 0)) : max(target, 0)
        player.seek(to: clamped)
        return clamped
    }

    func setRepeat(_ mode: ListenifyRepeatMode) {
        player.repeatMode = mode.mode
    }

    func setSpeed(_ speed: Double) throws -> Double {
        try require(FeatureFlags.playbackSpeed, "Playback speed")
        guard speed.isFinite, speed >= 0.5, speed <= 2 else { throw SiriError.nothingMatched(String(localized: "a speed between 0.5 and 2")) }
        player.speed = Float((speed * 20).rounded() / 20)
        return Double(player.speed)
    }

    func sleepAtEndOfSong() throws {
        try require(FeatureFlags.sleepTimer, "Sleep timer")
        guard player.current != nil else { throw SiriError.nothingPlaying }
        player.sleepAtEndOfSong()
    }

    func nowPlaying() -> ListenifyNowPlaying {
        let info = ListenifyNowPlaying()
        let radio = RadioPlaybackManager.shared
        if let station = radio.station {
            info.radioStation = station.name
            info.isPlaying = radio.isPlaying
            return info
        }
        guard let song = player.current else { return info }
        info.song = entity(song)
        info.isPlaying = player.isPlaying
        info.elapsedSeconds = player.precisePosition.rounded()
        info.remainingSeconds = max(player.duration - player.precisePosition, 0).rounded()
        info.source = player.playbackSource?.title
        info.shuffle = shuffleSetting
        info.repeatMode = ListenifyRepeatMode(player.repeatMode)
        info.upNextCount = player.upNext.count
        return info
    }

    func currentSong() throws -> Song {
        guard let song = player.current else { throw SiriError.nothingPlaying }
        return song
    }

    // MARK: Queue

    func enqueue(_ songs: [Song], next: Bool) throws {
        guard !songs.isEmpty else { throw SiriError.songMissing }
        try require(FeatureFlags.queue, "The queue")
        if player.current == nil {
            try start(songs, source: .named(String(localized: "Siri"), icon: "waveform"))
            return
        }
        if next {
            for song in songs.reversed() { player.playNext(song) }
        } else {
            player.addToQueue(songs)
        }
        persist()
    }

    func upcoming(limit: Int) -> [Song] { Array(player.upNext.prefix(max(limit, 0))) }

    func removeFromQueue(_ entity: ListenifySong) throws -> Song {
        let upNext = Array(player.upNext)
        guard !upNext.isEmpty else { throw SiriError.queueEmpty }
        guard let offset = upNext.firstIndex(where: { $0.videoId == entity.id }) else { throw SiriError.songNotInQueue }
        player.remove(at: IndexSet(integer: offset))
        persist()
        return upNext[offset]
    }

    /// `position` is 1-based within Up Next.
    func moveInQueue(_ entity: ListenifySong, to position: Int) throws -> Song {
        let upNext = Array(player.upNext)
        guard !upNext.isEmpty else { throw SiriError.queueEmpty }
        guard let offset = upNext.firstIndex(where: { $0.videoId == entity.id }) else { throw SiriError.songNotInQueue }
        let target = min(max(position, 1), upNext.count) - 1
        if target != offset {
            player.move(from: IndexSet(integer: offset), to: target > offset ? target + 1 : target)
            persist()
        }
        return upNext[offset]
    }

    func clearQueue() throws -> Int {
        let count = player.upNext.count
        guard count > 0 else { throw SiriError.queueEmpty }
        player.clearUpcoming()
        persist()
        return count
    }

    func shuffleQueue() throws {
        guard player.current != nil, !player.upNext.isEmpty else { throw SiriError.queueEmpty }
        if player.shuffled {
            player.reshuffleUpcoming()
        } else {
            player.selectShuffleMode(player.shuffleMode, enable: true)
        }
        persist()
    }

    func restorePreviousQueue() throws {
        guard player.canUndoQueue else { throw SiriError.nothingToUndo }
        player.undoQueueChange()
        persist()
    }

    func saveQueueAsPlaylist(named name: String?) throws -> LocalPlaylist {
        let songs = (player.current.map { [$0] } ?? []) + Array(player.upNext)
        guard !songs.isEmpty else { throw SiriError.queueEmpty }
        let fallback = String(localized: "Queue · \(Date().formatted(date: .abbreviated, time: .shortened))")
        return try createPlaylist(named: name ?? fallback, songs: songs)
    }
}
