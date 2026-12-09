import Foundation
import OpenTuneCore

@available(iOS 27.0, *)
@MainActor
extension SiriManager {
    func validatedRoutineConfiguration(
        source: ListenifyPlaylistSource?,
        playlist: ListenifyPlaylist?,
        artist: String?,
        album: String?,
        genre: String?,
        mood: ListenifyMood?,
        shuffle: ListenifyShuffleSetting?,
        djMode: ListenifyDJMode?,
        audioSetting: ListenifyAudioSetting?,
        automaticTransitions: Bool?,
        downloadOffline: Bool?,
        durationMinutes: Int?,
        recommendationKind: ListenifyRecommendationKind?,
        excludedArtists: [String]?,
        requiresOffline: Bool?
    ) throws -> ListenifyMusicRoutineConfiguration {
        if source == nil, playlist == nil, recommendationKind == nil {
            throw SiriError.emptyCollection(String(localized: "a music source"))
        }
        if let durationMinutes, durationMinutes < 5 || durationMinutes > 1_440 { throw SiriError.invalidMinutes }
        return ListenifyMusicRoutineConfiguration(
            sourceRaw: source?.rawValue,
            playlistID: playlist?.id,
            playlistName: playlist?.title,
            artist: artist?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            album: album?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            genre: genre?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            moodRaw: mood?.rawValue,
            shuffleRaw: shuffle?.rawValue,
            djModeRaw: djMode?.rawValue,
            audioSettingRaw: audioSetting?.rawValue,
            transitionRaw: automaticTransitions == true ? ListenifyAudioSetting.automaticTransitions.rawValue : nil,
            downloadOffline: downloadOffline ?? false,
            durationMinutes: durationMinutes,
            recommendationKindRaw: recommendationKind?.rawValue,
            excludedArtists: (excludedArtists ?? []).compactMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty },
            requiresOffline: requiresOffline ?? false
        )
    }

    func createRoutine(named name: String, configuration: ListenifyMusicRoutineConfiguration) throws -> ListenifyMusicRoutine {
        ListenifyMusicRoutine(try ListenifyMusicRoutineStore.shared.create(name: name, configuration: configuration))
    }

    func renameRoutine(_ routine: ListenifyMusicRoutine, to name: String) throws -> ListenifyMusicRoutine {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SiriError.invalidRoutineName }
        if let existing = ListenifyMusicRoutineStore.shared.routine(named: trimmed), existing.id != routine.id {
            throw SiriError.appMessage(String(localized: "A music routine with that name already exists."))
        }
        return ListenifyMusicRoutine(try ListenifyMusicRoutineStore.shared.update(routine.id) { $0.name = trimmed })
    }

    func modifyRoutine(
        _ routine: ListenifyMusicRoutine,
        name: String?,
        source: ListenifyPlaylistSource?,
        playlist: ListenifyPlaylist?,
        artist: String?,
        album: String?,
        genre: String?,
        mood: ListenifyMood?,
        shuffle: ListenifyShuffleSetting?,
        djMode: ListenifyDJMode?,
        audioSetting: ListenifyAudioSetting?,
        automaticTransitions: Bool?,
        downloadOffline: Bool?,
        durationMinutes: Int?,
        recommendationKind: ListenifyRecommendationKind?,
        excludedArtists: [String]?,
        requiresOffline: Bool?
    ) throws -> ListenifyMusicRoutine {
        if let durationMinutes, durationMinutes < 5 || durationMinutes > 1_440 { throw SiriError.invalidMinutes }
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedName {
            guard !trimmedName.isEmpty else { throw SiriError.invalidRoutineName }
            if let existing = ListenifyMusicRoutineStore.shared.routine(named: trimmedName), existing.id != routine.id {
                throw SiriError.appMessage(String(localized: "A music routine with that name already exists."))
            }
        }
        let replacementMusicSelection = playlist != nil || (source != nil && source != .recommendations)
        let record = try ListenifyMusicRoutineStore.shared.update(routine.id) { record in
            if let trimmedName { record.name = trimmedName }
            if let source {
                record.configuration.sourceRaw = source.rawValue
                record.configuration.playlistID = nil
                record.configuration.playlistName = nil
                if source != .recommendations { record.configuration.recommendationKindRaw = nil }
            }
            if let playlist {
                record.configuration.playlistID = playlist.id
                record.configuration.playlistName = playlist.title
                record.configuration.sourceRaw = nil
                record.configuration.recommendationKindRaw = nil
            }
            if let artist { record.configuration.artist = artist.nilIfEmpty }
            if let album { record.configuration.album = album.nilIfEmpty }
            if let genre { record.configuration.genre = genre.nilIfEmpty }
            if let mood { record.configuration.moodRaw = mood.rawValue }
            if let shuffle { record.configuration.shuffleRaw = shuffle.rawValue }
            if let djMode { record.configuration.djModeRaw = djMode.rawValue }
            if let audioSetting { record.configuration.audioSettingRaw = audioSetting.rawValue }
            if let automaticTransitions { record.configuration.transitionRaw = automaticTransitions ? ListenifyAudioSetting.automaticTransitions.rawValue : nil }
            if let downloadOffline { record.configuration.downloadOffline = downloadOffline }
            if let durationMinutes { record.configuration.durationMinutes = durationMinutes }
            if let recommendationKind, !replacementMusicSelection {
                record.configuration.recommendationKindRaw = recommendationKind.rawValue
                let usesRecommendationsSource = record.configuration.sourceRaw.flatMap(ListenifyPlaylistSource.init(rawValue:)) == .recommendations
                if !usesRecommendationsSource {
                    record.configuration.sourceRaw = nil
                    record.configuration.playlistID = nil
                    record.configuration.playlistName = nil
                }
            }
            if let excludedArtists { record.configuration.excludedArtists = excludedArtists.compactMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty } }
            if let requiresOffline { record.configuration.requiresOffline = requiresOffline }
        }
        return ListenifyMusicRoutine(record)
    }

    func duplicateRoutine(_ routine: ListenifyMusicRoutine, name: String?) throws -> ListenifyMusicRoutine {
        guard let original = ListenifyMusicRoutineStore.shared.routine(routine.id) else { throw SiriError.routineMissing }
        let base = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "\(original.name) Copy"
        var candidate = base
        var suffix = 2
        while ListenifyMusicRoutineStore.shared.routine(named: candidate) != nil {
            candidate = "\(base) \(suffix)"
            suffix += 1
        }
        return ListenifyMusicRoutine(try ListenifyMusicRoutineStore.shared.create(name: candidate, configuration: original.configuration))
    }

    func deleteRoutine(_ routine: ListenifyMusicRoutine) throws {
        try ListenifyMusicRoutineStore.shared.delete(routine.id)
    }

    func routines() -> [ListenifyMusicRoutine] {
        ListenifyMusicRoutineStore.shared.all().map(ListenifyMusicRoutine.init)
    }

    /// Executes a stored routine as one validated workflow. Routines never schedule themselves;
    /// they only run when explicitly invoked through Siri, Shortcuts or this app intent.
    func executeRoutine(_ routineEntity: ListenifyMusicRoutine) async throws -> (songCount: Int, queuedDownloads: Int, djDirection: String?) {
        guard let record = ListenifyMusicRoutineStore.shared.routine(routineEntity.id) else {
            throw SiriError.routineMissing
        }
        let configuration = record.configuration
        var count = 0
        var queued = 0
        var direction: String?

        var previousAudioSettings: [(ListenifyAudioSetting, Bool)] = []
        try await executeWorkflow("musicRoutine.\(record.id)", steps: [
            SiriWorkflowStep("configureAudio", required: false, action: { manager in
                let settings = [configuration.transitionRaw, configuration.audioSettingRaw].compactMap { raw -> ListenifyAudioSetting? in
                    guard let raw else { return nil }
                    return ListenifyAudioSetting(rawValue: raw)
                }
                do {
                    for setting in settings {
                        if !previousAudioSettings.contains(where: { $0.0 == setting }) {
                            previousAudioSettings.append((setting, manager.isEnabled(setting)))
                        }
                        try manager.setAudioSetting(setting, enabled: true)
                    }
                } catch {
                    for (setting, enabled) in previousAudioSettings.reversed() {
                        try? manager.setAudioSetting(setting, enabled: enabled)
                    }
                    throw error
                }
                return "configured audio"
            }, rollback: { manager in
                for (setting, enabled) in previousAudioSettings.reversed() {
                    try? manager.setAudioSetting(setting, enabled: enabled)
                }
            }),
            SiriWorkflowStep("selectMusic") { manager in
                let songs = try await manager.routineSongs(configuration)
                count = songs.count
                return "selected \(count) songs"
            },
            SiriWorkflowStep("prepareOffline", required: configuration.downloadOffline) { manager in
                guard configuration.downloadOffline else { return "downloads not requested" }
                let songs = try await manager.routineSongs(configuration)
                queued = try manager.queueDownloadsIfNeeded(songs, title: record.name)
                return "queued \(queued) downloads"
            },
            SiriWorkflowStep("startPlayback") { manager in
                let songs = try await manager.routineSongs(configuration)
                guard !songs.isEmpty else { throw SiriError.emptyCollection(record.name) }
                let shuffle = configuration.shuffleRaw.flatMap(ListenifyShuffleSetting.init(rawValue:))
                if let djRaw = configuration.djModeRaw, let mode = ListenifyDJMode(rawValue: djRaw) {
                    let djSongs = configuration.requiresOffline ? songs.filter { !$0.isLocalTrack } : songs
                    guard !djSongs.isEmpty else { throw SiriError.emptyCollection(record.name) }
                    let instruction = mode == .mood ? configuration.moodRaw : nil
                    direction = try await manager.startDJ(mode: mode, instruction: instruction, seed: djSongs, offlineOnly: configuration.requiresOffline)
                } else {
                    try manager.start(songs, source: .named(record.name, icon: "calendar.badge.clock"), shuffle: shuffle)
                }
                return "started playback"
            },
        ])

        _ = try ListenifyMusicRoutineStore.shared.update(record.id) { $0.lastRunAt = Date() }
        return (count, queued, direction)
    }

    private func routineSongs(_ configuration: ListenifyMusicRoutineConfiguration) async throws -> [Song] {
        var songs: [Song]
        let configuredSource = configuration.sourceRaw.flatMap(ListenifyPlaylistSource.init(rawValue:))
        if let playlistID = configuration.playlistID {
            guard let playlist = library.playlist(playlistID) else { throw SiriError.playlistMissing }
            songs = playlist.songs
        } else if let kindRaw = configuration.recommendationKindRaw,
                  let kind = ListenifyRecommendationKind(rawValue: kindRaw),
                  configuredSource == nil || configuredSource == .recommendations {
            songs = try await recommendations(kind, limit: 200)
        } else {
            let source = configuredSource ?? .favorites
            songs = try await self.songs(from: source, limit: 500)
        }

        if let artist = configuration.artist?.lowercased(), !artist.isEmpty {
            songs = songs.filter { $0.artist.lowercased().contains(artist) }
        }
        if let album = configuration.album?.lowercased(), !album.isEmpty {
            songs = songs.filter { ($0.albumName ?? "").lowercased().contains(album) }
        }
        if let genre = configuration.genre?.lowercased(), !genre.isEmpty {
            songs = songs.filter { ($0.genre ?? "").lowercased().contains(genre) }
        }
        if !configuration.excludedArtists.isEmpty {
            let excluded = Set(configuration.excludedArtists.map { $0.lowercased() })
            songs = songs.filter { song in !excluded.contains { song.artist.lowercased().contains($0) } }
        }
        if configuration.requiresOffline {
            songs = songs.filter { $0.isLocalTrack || library.isDownloaded($0) }
        }
        if let minutes = configuration.durationMinutes {
            let target = Int64(minutes) * 60_000
            var total: Int64 = 0
            songs = songs.filter { song in
                guard total < target else { return false }
                total += max(song.durationMs, 30_000)
                return true
            }
        }
        guard !songs.isEmpty else { throw SiriError.emptyCollection(String(localized: "that routine")) }
        resolver.remember(songs)
        return songs
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
