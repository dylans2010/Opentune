import AppIntents
import Foundation
import OpenTuneCore
import RecommendationKit

@available(iOS 27.0, *)
extension SiriManager {
    /// Bounded wait for work an existing manager started asynchronously. Returns whether the condition was met.
    func wait(upTo timeout: Duration = .seconds(22), until condition: @MainActor () -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            try Task.checkCancellation()
            if clock.now >= deadline { return false }
            try await Task.sleep(for: .milliseconds(200))
        }
        return true
    }

    // MARK: DJ

    private var dj: DJSession { DJSession.shared }

    /// Starts or redirects the DJ and reports the real outcome the DJ engine produced.
    func startDJ(mode: ListenifyDJMode?, instruction: String?, seed: [Song]? = nil, offlineOnly: Bool = false) async throws -> String {
        try require(FeatureFlags.dj, "The DJ")
        if RadioPlaybackManager.shared.isActive { RadioPlaybackManager.shared.stop() }
        if let seed, let first = seed.first {
            // A playlist-based session: play the playlist's opening song so the DJ continues from its sound.
            try start([first], source: .dj)
        }
        let trimmed = instruction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            dj.instruct(trimmed, offlineOnly: offlineOnly)
        } else if dj.isActive, let mode {
            dj.setMode(mode.mode, offlineOnly: offlineOnly)
        } else {
            dj.start(mode: mode?.mode, offlineOnly: offlineOnly)
        }
        let finished = try await wait { !self.dj.isGenerating }
        guard finished else { throw SiriError.stillPreparing(String(localized: "the DJ session")) }
        guard dj.isActive else {
            throw dj.message.map(SiriError.appMessage) ?? SiriError.noRecommendations
        }
        persist()
        return dj.direction.title
    }

    func requireDJ() throws {
        try require(FeatureFlags.dj, "The DJ")
        guard dj.isActive else { throw SiriError.djInactive }
    }

    func setDJMood(_ mood: ListenifyMood) async throws -> String {
        try requireDJ()
        dj.changeMood(mood.kind)
        _ = try await wait { !self.dj.isGenerating }
        return dj.direction.title
    }

    func djFeedback(_ feedback: ListenifyDJFeedback) throws -> Song {
        try requireDJ()
        let song = try currentSong()
        switch feedback {
        case .moreLikeThis: dj.more(like: song)
        case .lessLikeThis: dj.less(like: song)
        case .notThisSong: dj.notThisSong(song)
        case .avoidArtist: dj.avoidArtist(song)
        }
        return song
    }

    func refreshDJ() async throws -> String {
        try requireDJ()
        dj.regenerate()
        let finished = try await wait { !self.dj.isGenerating }
        guard finished else { throw SiriError.stillPreparing(String(localized: "new DJ picks")) }
        return dj.direction.title
    }

    /// The reason the DJ or the recommendation system actually recorded for a song. Never synthesised.
    func explanation(for song: Song) async throws -> String {
        if let text = dj.explanation(for: song) { return text }
        if SmartShuffleController.shared.recommendationIds.contains(song.videoId) {
            return String(localized: "Smart Shuffle added \(song.title) as a recommendation based on the songs in this queue and your listening history.")
        }
        throw SiriError.noExplanation
    }

    func setDJVoice(_ enabled: Bool) throws {
        try require(FeatureFlags.djVoice, "DJ Voice")
        DJVoiceSettings.voiceEnabled = enabled
    }

    func saveDJSession() throws -> LocalPlaylist {
        try requireDJ()
        guard dj.canSave, let id = dj.saveAsPlaylist(), let playlist = library.playlist(id) else {
            throw SiriError.emptyCollection(String(localized: "The DJ session"))
        }
        library.flushPersistence()
        return playlist
    }

    func endDJ() throws {
        try requireDJ()
        dj.stop()
        persist()
    }

    var djStatus: String {
        guard FeatureFlags.isEnabled(FeatureFlags.dj) else { return String(localized: "The DJ isn't available in this version of Listenify.") }
        guard dj.isActive else { return String(localized: "The Listenify DJ is off.") }
        let voice = DJVoiceSettings.voiceEnabled ? String(localized: "DJ Voice is on") : String(localized: "DJ Voice is off")
        return String(localized: "The DJ is playing \(dj.direction.title) in \(dj.mode.rawValue) mode with \(dj.upcoming.count) songs lined up. \(voice).")
    }

    // MARK: Recommendations

    func recommendations(_ kind: ListenifyRecommendationKind, limit: Int) async throws -> [Song] {
        try require(FeatureFlags.recommendations, "Recommendations")
        let limit = min(max(limit, 1), 100)
        let manager = UserMusicRecommendationManager.shared
        let exclude = Set(player.queue.map(\.videoId))
        var songs: [Song]
        switch kind {
        case .forYou:
            songs = await manager.recommendations(for: .forYouRightNow, seed: player.current, limit: limit, excluding: exclude)
            if songs.isEmpty { songs = library.recommendedSongs }
        case .discovery:
            songs = await manager.recommendations(for: .discover, seed: player.current, limit: limit, excluding: exclude)
            if songs.isEmpty { songs = library.personalizedFreshCandidates }
        case .rediscover:
            try require(FeatureFlags.rediscover, "Rediscover")
            if RediscoverStore.shared.collections.isEmpty { await RediscoverStore.shared.refreshAndWait() }
            var seen = Set<String>()
            songs = RediscoverStore.shared.collections.flatMap(\.songs).filter { seen.insert($0.videoId).inserted }
        case .recentListening:
            guard let seed = library.recent.first else { throw SiriError.noRecommendations }
            songs = await manager.recommendations(for: .relatedTracks, seed: seed, limit: limit, excluding: exclude)
            if songs.isEmpty, !isOffline { songs = (try? await MusicRepository.radio(after: seed)) ?? [] }
        case .notHeardLately:
            songs = self.songs(in: .notPlayedLately)
        case .timeOfDay:
            songs = await manager.recommendations(for: .moodStations, seed: player.current, limit: limit, excluding: exclude)
            if songs.isEmpty { songs = library.recommendedSongs }
        }
        guard !songs.isEmpty else { throw SiriError.noRecommendations }
        resolver.remember(songs)
        return Array(songs.prefix(limit))
    }

    func playRecommendations(_ kind: ListenifyRecommendationKind) async throws -> (title: String, count: Int) {
        if kind == .timeOfDay, FeatureFlags.isEnabled(FeatureFlags.moodStations) {
            await MoodStationManager.shared.ensureLoaded()
            if let station = MoodStationManager.shared.stations.first {
                return (try await startMoodStation(id: station.id), 0)
            }
        }
        let songs = try await recommendations(kind, limit: 50)
        let title = String(localized: ListenifyRecommendationKind.caseDisplayRepresentations[kind]?.title ?? "Recommendations")
        try start(songs, source: .named(title, icon: "sparkles"))
        return (title, songs.count)
    }

    func similarSongs(to song: Song, limit: Int) async throws -> [Song] {
        let limit = min(max(limit, 1), 100)
        var songs = await UserMusicRecommendationManager.shared.recommendations(
            for: .relatedTracks, seed: song, limit: limit, excluding: [song.videoId]
        )
        if songs.count < 5 {
            guard !isOffline else { throw SiriError.offline }
            let radio = (try? await MusicRepository.radio(after: song)) ?? []
            var seen = Set(songs.map(\.videoId) + [song.videoId])
            songs += radio.filter { seen.insert($0.videoId).inserted }
        }
        guard !songs.isEmpty else { throw SiriError.radioUnavailable }
        resolver.remember(songs)
        return Array(songs.prefix(limit))
    }

    func similarSongs(toArtist artist: SiriEntityResolver.ArtistGroup, limit: Int) async throws -> [Song] {
        guard let seed = artist.songs.max(by: { library.playCount(for: $0.videoId) < library.playCount(for: $1.videoId) }) else {
            throw SiriError.artistMissing
        }
        let related = try await similarSongs(to: seed, limit: limit * 2)
        let other = related.filter { SiriEntityResolver.artistKey($0.artist) != artist.key }
        return Array((other.isEmpty ? related : other).prefix(limit))
    }

    func recommendationFeedback(liked: Bool, song: Song) async throws {
        try require(FeatureFlags.recommendations, "Recommendations")
        await UserMusicRecommendationManager.shared.recordDJFeedback(for: song, liked: liked)
        if dj.isActive {
            if liked { dj.more(like: song) } else { dj.less(like: song) }
        }
    }

    /// Apple audio schema: start a station from the song that is playing now.
    func createStationFromNowPlaying() async throws -> String {
        try require(FeatureFlags.radio, "Radio")
        guard player.current != nil else { throw SiriError.nothingPlaying }
        return try await startRadio(songID: nil)
    }

    // MARK: Mood stations and mixes

    func startMoodStation(id: String) async throws -> String {
        try require(FeatureFlags.moodStations, "Mood Stations")
        let manager = MoodStationManager.shared
        await manager.ensureLoaded()
        guard let station = manager.station(id) else { throw SiriError.stationMissing }
        if RadioPlaybackManager.shared.isActive { RadioPlaybackManager.shared.stop() }
        manager.start(id)
        let finished = try await wait { manager.startingStationID == nil }
        guard finished else { throw SiriError.stillPreparing(station.name) }
        guard manager.activeStationID == id else {
            throw manager.errorMessage.map(SiriError.appMessage) ?? SiriError.noRecommendations
        }
        persist()
        return station.name
    }

    func moodStation(for mood: ListenifyMood) async -> MoodStation? {
        await MoodStationManager.shared.ensureLoaded()
        return MoodStationManager.shared.stations.first { $0.kind == mood.kind }
    }

    func createMoodStation(describing prompt: String) async throws -> MoodStation {
        try require(FeatureFlags.moodStations, "Mood Stations")
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { throw SiriError.invalidName }
        await MoodStationManager.shared.ensureLoaded()
        guard let station = await MoodStationManager.shared.createStation(describing: prompt) else {
            throw MoodStationManager.shared.errorMessage.map(SiriError.appMessage) ?? SiriError.generationFailed
        }
        return station
    }

    func playMix(_ entity: ListenifyMix, shuffle: ListenifyShuffleSetting?) throws -> MixContent {
        guard let mix = mix(entity.id) else { throw SiriError.mixMissing }
        try start(mix.songs, source: .named(mix.title, icon: "sparkles.rectangle.stack"), shuffle: shuffle)
        return mix
    }

    // MARK: Statistics (Rewind)

    func statisticsSummary(_ period: ListenifyPeriod) async throws -> (summary: PeriodSummary, entity: ListenifyListeningSummary) {
        try require(FeatureFlags.listeningStatistics, "Rewind")
        let manager = ListeningStatisticsManager.shared
        await manager.prepareForDisplay()
        let summary = try await manager.store.summary(for: period.statisticsPeriod, limit: 50)
        let streaks = await manager.store.streaks()
        let entity = ListenifyListeningSummary()
        entity.period = String(localized: ListenifyPeriod.caseDisplayRepresentations[period]?.title ?? "")
        entity.listeningMinutes = Int(summary.totals.listenedMs / 60_000)
        entity.plays = summary.totals.plays
        entity.uniqueSongs = summary.uniqueSongs
        entity.uniqueArtists = summary.uniqueArtists
        entity.topSong = summary.topSongs.first.map { [$0.name, $0.subtitle].compactMap { $0 }.joined(separator: " — ") }
        entity.topArtist = summary.topArtists.first?.name
        entity.topAlbum = summary.topAlbums.first?.name
        entity.topGenre = summary.topGenres.first?.name
        entity.activeDays = summary.activeDays
        entity.currentStreakDays = streaks.currentLength
        entity.longestStreakDays = streaks.longestLength
        entity.newArtists = summary.newArtists.prefix(10).map(\.name)
        return (summary, entity)
    }

    func chart(_ kind: ListenifyChartKind, period: ListenifyPeriod, limit: Int) async throws -> [StatisticsRankedEntry] {
        let summary = try await statisticsSummary(period).summary
        let entries: [StatisticsRankedEntry]
        switch kind {
        case .songs: entries = summary.topSongs
        case .artists: entries = summary.topArtists
        case .albums: entries = summary.topAlbums
        case .genres: entries = summary.topGenres
        case .newArtists: entries = summary.newArtists
        }
        guard !entries.isEmpty else { throw SiriError.noStatistics }
        return Array(entries.prefix(min(max(limit, 1), 50)))
    }

    /// Real songs for a period's top-song chart, taken from the library or the statistics store's own record.
    func topSongs(_ period: ListenifyPeriod, limit: Int) async throws -> [Song] {
        let entries = try await chart(.songs, period: period, limit: limit)
        var songs: [Song] = []
        for entry in entries {
            if let song = resolver.song(entry.key) {
                songs.append(song)
            } else if let info = await ListeningStatisticsManager.shared.store.songInfo(entry.key) {
                songs.append(Song(
                    videoId: info.videoId, title: info.title, artist: info.artist, thumbnailUrl: info.thumbnail,
                    durationText: info.durationText, artistId: info.artistId, albumId: info.albumId, albumName: info.album,
                    isVideo: info.isVideo, localFileName: info.localFileName, genre: info.genre, releaseYear: info.year
                ))
            }
        }
        let playable = songs.filter { !$0.isLocalTrack || library.importedTracks.contains($0) }
        guard !playable.isEmpty else { throw SiriError.noStatistics }
        resolver.remember(playable)
        return playable
    }

    // MARK: Radio

    private var radio: RadioPlaybackManager { RadioPlaybackManager.shared }

    func radioStation(id: String) async throws -> RadioStation {
        if !radio.favoritesLoaded { await radio.refreshUserData() }
        if let known = (radio.favorites + radio.recentlyPlayed.map(\.station) + [radio.station].compactMap { $0 }).first(where: { $0.id == id }) {
            return known
        }
        guard !isOffline else { throw SiriError.offline }
        do { return try await RadioService.shared.station(id: id) } catch { throw SiriError.stationMissing }
    }

    func playRadioStation(id: String) async throws -> String {
        try require(FeatureFlags.radio, "Radio")
        guard !isOffline else { throw SiriError.offline }
        let station = try await radioStation(id: id)
        return try await play(station)
    }

    func play(_ station: RadioStation) async throws -> String {
        try require(FeatureFlags.radio, "Radio")
        player.prepareForRadio()
        radio.play(station)
        let settled = try await wait(upTo: .seconds(12)) { self.radio.isPlaying || self.radio.errorMessage != nil }
        if let message = radio.errorMessage { throw SiriError.appMessage(message) }
        guard settled || radio.station?.id == station.id else { throw SiriError.stationsUnavailable }
        return station.name
    }

    func playRadio(tag: String?, country: String?) async throws -> String {
        try require(FeatureFlags.radio, "Radio")
        guard !isOffline else { throw SiriError.offline }
        let tag = tag?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let country = country?.trimmingCharacters(in: .whitespacesAndNewlines)
        let stations: [RadioStation]
        do {
            stations = try await RadioService.shared.search(filter: RadioFilter(
                tag: tag.flatMap { $0.isEmpty ? nil : $0 }, country: country.flatMap { $0.isEmpty ? nil : $0 }, limit: 20
            ))
        } catch {
            throw SiriError.stationsUnavailable
        }
        guard let station = stations.first(where: \.lastCheckOK) ?? stations.first else {
            throw SiriError.nothingMatched([tag, country].compactMap { $0 }.joined(separator: ", "))
        }
        return try await play(station)
    }

    func findRadioStations(matching text: String, limit: Int = 15) async throws -> [RadioStation] {
        try require(FeatureFlags.radio, "Radio")
        guard !isOffline else { throw SiriError.offline }
        do {
            return try await RadioService.shared.search(text: text, filter: RadioFilter(limit: limit))
        } catch {
            throw SiriError.stationsUnavailable
        }
    }

    func setRadioFavorite(_ favorite: Bool, stationID: String?) async throws -> String {
        try require(FeatureFlags.radio, "Radio")
        let station: RadioStation
        if let stationID {
            station = try await radioStation(id: stationID)
        } else {
            guard let current = radio.station else { throw SiriError.radioInactive }
            station = current
        }
        if !radio.favoritesLoaded { await radio.refreshUserData() }
        if radio.isFavorite(station) != favorite { await radio.toggleFavorite(station) }
        return station.name
    }

    func stopRadio() throws -> String {
        guard let station = radio.station else { throw SiriError.radioInactive }
        radio.stop()
        return station.name
    }
}
